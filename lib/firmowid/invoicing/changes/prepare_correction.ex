defmodule Firmowid.Invoicing.Changes.PrepareCorrection do
  @moduledoc """
  Ash change that prepares a correction invoice (KOR) from a VAT invoice.

  Reads the original invoice from the `original_invoice_id` argument,
  finds the latest snapshot in the correction chain, and copies seller/buyer/payment
  fields to the changeset. Sets `ksef_invoice_kind: :kor` and `corrected_invoice_id`.

  Loads `:effective_snapshot`, then reloads needed fields on that struct — a bare
  `:struct` calc result leaves attributes as `%Ash.NotLoaded{}`.

  Omitted fields and Ash defaults inherit the latest snapshot, including sale
  and due dates. Explicit values (also nil and false) are preserved, except for
  buyer tax identity fields, which always come from the snapshot, and cash
  accounting where the invoice has no such choice. A display name that only repeated
  a consumer's name is dropped when the correction changes that name.

  Stores the loaded original as `context.corrected_invoice` and the effective
  snapshot as `context.invoice_reference` for read-only preview assembly.
  Lookup, loading, and eligibility failures are added to the changeset.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Ksef.SubmissionInfo

  @account_details [
    :seller_account_swift,
    :seller_account_own_bank,
    :seller_account_bank_name,
    :seller_account_description
  ]
  @copied_fields [
    :seller_nip,
    :seller_vat_prefix,
    :seller_display_name,
    :seller_address,
    :seller_name,
    :seller_surname,
    :seller_account_number,
    :seller_account_swift,
    :seller_account_own_bank,
    :seller_account_bank_name,
    :seller_account_description,
    :vat_exemption_type,
    :vat_exemption_basis,
    :counterparty_id,
    :buyer_type,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_display_name,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_other_tax_id,
    :buyer_is_different_mail_address,
    :buyer_mail_address,
    :buyer_mail_country,
    :buyer_email,
    :buyer_phone,
    :buyer_description,
    :should_send_emails,
    # Do not copy invoice/internal notes into corrections; corrections start fresh
    :buyer_pesel,
    :invoice_type,
    :payment_method,
    :payment_description,
    :currency,
    :is_reverse_charge,
    :is_cash_account,
    :split_payment,
    :related_parties,
    :receipt_invoice,
    :sale_date,
    :due_date
  ]

  @forced_snapshot_fields [
    :invoice_type,
    :buyer_type,
    :buyer_id,
    :buyer_pesel,
    :buyer_country,
    :buyer_other_tax_id
  ]

  @latest_snapshot_load [
    :sales_invoice_items,
    :third_parties,
    :invoice_number,
    :ksef_number,
    :sale_date,
    :due_date,
    :currency_rate_source,
    :nbp_table,
    :nbp_table_date,
    :invoice_type | @copied_fields
  ]

  @impl true
  def change(changeset, _opts, context) do
    original_invoice_id = Ash.Changeset.get_argument(changeset, :original_invoice_id)

    # During AshPhoenix.Form validation, the argument may not be set yet.
    # Skip preparation and let the required argument validation handle it.
    if is_nil(original_invoice_id) do
      changeset
    else
      do_prepare(changeset, original_invoice_id, context)
    end
  end

  defp do_prepare(changeset, original_invoice_id, context) do
    opts = Ash.Context.to_opts(context)

    with {:ok, original_invoice} <-
           SalesInvoice.by_id(
             original_invoice_id,
             Keyword.put(opts, :load, [
               :effective_snapshot,
               :is_correctable,
               :third_parties,
               corrections: [
                 :ksef_number,
                 :ksef_exemption,
                 :ksef_offline_xml,
                 :ksef_session_reference_number,
                 :corrected_invoice_id,
                 :locked_at
               ]
             ])
           ),
         :ok <- validate_correctable(original_invoice),
         :ok <- validate_submission(original_invoice),
         :ok <- validate_corrections_in_ksef(original_invoice),
         {:ok, latest_snapshot} <-
           Ash.load(original_invoice.effective_snapshot, @latest_snapshot_load, opts),
         {:ok, organization} <- Core.get_organization(original_invoice.organization_id, opts) do
      changeset
      |> prepare_from_snapshot(original_invoice, latest_snapshot)
      |> keep_cash_accounting_without_choice(organization, latest_snapshot)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  # Cash accounting is a choice only on a VAT payer's domestic invoice, as in
  # `PrepareInvoiceSeller`. Elsewhere a correction keeps the corrected invoice's value.
  defp keep_cash_accounting_without_choice(changeset, organization, latest_snapshot) do
    if organization.is_vat_payer and latest_snapshot.invoice_type == :poland do
      changeset
    else
      Ash.Changeset.force_change_attribute(
        changeset,
        :is_cash_account,
        latest_snapshot.is_cash_account
      )
    end
  end

  defp validate_correctable(%SalesInvoice{is_correctable: true}), do: :ok

  defp validate_correctable(_original_invoice) do
    {:error, field: :original_invoice_id, message: gettext_noop("Choose an issued VAT invoice to correct.")}
  end

  # The next correction corrects the state KSeF holds: it waits until KSeF numbered every
  # correction before it, one still being sent as well as one issued offline.
  defp validate_corrections_in_ksef(original_invoice) do
    case SalesInvoiceChain.correction_awaiting_ksef(original_invoice) do
      nil ->
        :ok

      pending ->
        submission = SubmissionInfo.for_invoice(pending)

        {:error, field: :original_invoice_id, message: SubmissionInfo.edit_unavailable_reason(pending, submission)}
    end
  end

  defp validate_submission(invoice) do
    submission = SubmissionInfo.for_invoice(invoice)

    if SubmissionInfo.edit_unavailable?(invoice, submission) do
      {:error, field: :original_invoice_id, message: SubmissionInfo.edit_unavailable_reason(invoice, submission)}
    else
      :ok
    end
  end

  defp prepare_from_snapshot(changeset, original_invoice, latest_snapshot) do
    account_details_given = Enum.filter(@account_details, &explicit?(changeset, &1))

    # Defaults are changes too, but they are not caller intent. Preserve explicit
    # values (including nil/false) and replace omitted/defaulted fields with the snapshot.
    changeset =
      @copied_fields
      |> Enum.reduce(changeset, fn field, cs ->
        if explicit?(cs, field) do
          cs
        else
          Ash.Changeset.force_change_attribute(cs, field, Map.get(latest_snapshot, field))
        end
      end)
      |> drop_details_of_another_account(latest_snapshot, account_details_given)
      |> drop_description_of_coded_payment()
      |> drop_display_name_of_former_name(latest_snapshot)

    # Buyer tax identity must stay stable across corrections.
    # We force the identity-driving fields from the latest effective snapshot
    # so accidental blank/hidden form params cannot change the derived KSeF buyer ID type.
    changeset =
      Enum.reduce(@forced_snapshot_fields, changeset, fn field, cs ->
        Ash.Changeset.force_change_attribute(cs, field, Map.get(latest_snapshot, field))
      end)

    changeset
    |> Ash.Changeset.force_change_attribute(:ksef_invoice_kind, :kor)
    |> Ash.Changeset.force_change_attribute(:corrected_invoice_id, original_invoice.id)
    |> Ash.Changeset.force_change_attribute(:organization_id, original_invoice.organization_id)
    |> Ash.Changeset.set_context(%{
      corrected_invoice: original_invoice,
      invoice_reference: latest_snapshot
    })
  end

  defp explicit?(changeset, field),
    do: field not in changeset.defaults and Ash.Changeset.changing_attribute?(changeset, field)

  # The SWIFT code, own-bank marker, bank name and description belong to the corrected invoice's
  # account; another account chosen in the correction would otherwise be shown with the old
  # account's details.
  defp drop_details_of_another_account(changeset, latest_snapshot, details_given) do
    if Ash.Changeset.get_attribute(changeset, :seller_account_number) ==
         latest_snapshot.seller_account_number do
      changeset
    else
      Enum.reduce(@account_details -- details_given, changeset, fn field, cs ->
        Ash.Changeset.force_change_attribute(cs, field, nil)
      end)
    end
  end

  # Another payment method has free text instead of a code. Choosing a coded method in the
  # correction removes the description inherited from the corrected invoice.
  defp drop_description_of_coded_payment(changeset) do
    if Ash.Changeset.get_attribute(changeset, :payment_method) do
      Ash.Changeset.force_change_attribute(changeset, :payment_description, nil)
    else
      changeset
    end
  end

  # An import keeps a consumer's name as the display name too, and KSeF is sent the display name
  # first. Kept, it would state the former name in a correction of that very name. A display name
  # of its own, or one typed in the correction, stays.
  defp drop_display_name_of_former_name(changeset, %{buyer_type: :individual} = latest_snapshot) do
    former_name = words([latest_snapshot.buyer_given_name, latest_snapshot.buyer_surname])

    name =
      words([
        Ash.Changeset.get_attribute(changeset, :buyer_given_name),
        Ash.Changeset.get_attribute(changeset, :buyer_surname)
      ])

    display_name = Ash.Changeset.get_attribute(changeset, :buyer_display_name)

    if name != former_name and display_name == latest_snapshot.buyer_display_name and
         words([display_name]) == former_name do
      Ash.Changeset.force_change_attribute(changeset, :buyer_display_name, nil)
    else
      changeset
    end
  end

  defp drop_display_name_of_former_name(changeset, _latest_snapshot), do: changeset

  defp words(names), do: Enum.flat_map(names, &String.split(&1 || ""))
end
