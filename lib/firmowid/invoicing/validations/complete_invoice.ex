defmodule Firmowid.Invoicing.Validations.CompleteInvoice do
  @moduledoc """
  Final invoice validation shared by issuance, complete saved drafts, previews and the KSeF import.

  ## Options

    * `:as_in_ksef?` — the buyer's tax ID and the payment details come from a document KSeF
      stores: an imported invoice, or a correction, which inherits them from the corrected
      invoice. FA(3) lets that document omit the buyer's tax ID (`BrakID`) and address, the
      country of a tax ID other than a NIP or an EU VAT number (`NrID`), the payment method and
      the account for a transfer, which Firmowid asks for when it issues an invoice itself. A
      correction keeps the address its corrected invoice states, and the country of an address
      needs the address.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Invoicing.Validations.ValidateBuyerIdRequired
  alias Firmowid.Invoicing.Validations.ValidateItemsNotEmpty
  alias Firmowid.Invoicing.Validations.ValidateSellerAccountForTransfer

  @required_fields [
    :buyer_address,
    :buyer_country,
    :currency,
    :issue_date,
    :sale_date,
    :due_date,
    :payment_method
  ]
  @currencies Enum.map(Money.known_currencies(), &to_string/1)

  @doc "Checks final identity and payment completeness without requiring an invoice number."
  @spec validate(Ash.Changeset.t(), keyword(), Ash.Resource.Validation.Context.t()) ::
          :ok | {:error, [Exception.t()]}
  @impl true
  def validate(changeset, opts, context) do
    required =
      changeset
      |> required_fields(opts, context)
      |> Enum.map(&{&1, gettext_noop("This field is required.")})

    errors =
      Enum.flat_map(seller_requirements() ++ required, fn {field, message} ->
        if blank?(Ash.Changeset.get_attribute(changeset, field)) do
          [InvalidAttribute.exception(field: field, message: message)]
        else
          []
        end
      end)

    errors = errors ++ currency_errors(changeset) ++ business_buyer_errors(changeset)

    errors =
      Enum.reduce(
        validations(changeset, opts),
        errors,
        fn {validation, validation_opts}, errors ->
          case validation.validate(changeset, validation_opts, context) do
            :ok -> errors
            {:error, error} -> errors ++ [InvalidAttribute.exception(error)]
          end
        end
      )

    case errors do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  # Seller details are copied from the organization, so the fix belongs in its settings, not the invoice form.
  defp seller_requirements do
    [
      seller_nip: gettext_noop("Complete the company NIP in the organization settings."),
      seller_display_name: gettext_noop("Complete the company name in the organization settings."),
      seller_address: gettext_noop("Complete the company address in the organization settings.")
    ]
  end

  # An invoice paid on issue states its payment date instead of a payment term.
  defp required_fields(changeset, opts, context) do
    refs = %{
      ksef_invoice_kind: Ash.Changeset.get_attribute(changeset, :ksef_invoice_kind),
      paid_on: Ash.Changeset.get_attribute(changeset, :paid_on)
    }

    calculate_opts = context |> Ash.Context.to_opts() |> Keyword.put(:refs, refs)

    fields =
      if Ash.calculate!(changeset.resource, :is_paid_on_issue, calculate_opts),
        do: @required_fields -- [:due_date],
        else: @required_fields

    fields =
      if Keyword.get(opts, :as_in_ksef?, false),
        do: fields |> address_in_ksef(changeset) |> country_in_ksef(changeset),
        else: fields

    # FA(3) states another payment method as free text instead of a payment method code, and an
    # imported document may state none.
    if Keyword.get(opts, :as_in_ksef?, false) or
         not blank?(Ash.Changeset.get_attribute(changeset, :payment_description)),
       do: fields -- [:payment_method],
       else: fields
  end

  # The document states a country only with the address, so without one the country of the address
  # would be lost.
  defp address_in_ksef(fields, changeset) do
    if corrects_stated_address?(changeset) or
         not blank?(Ash.Changeset.get_attribute(changeset, :buyer_address_country)),
       do: fields,
       else: fields -- [:buyer_address]
  end

  # A tax ID of an unknown country leaves the buyer without one, so an address needs its own.
  defp country_in_ksef(fields, changeset) do
    country_unknown? =
      Ash.Changeset.get_attribute(changeset, :buyer_other_tax_id) == true and
        blank?(Ash.Changeset.get_attribute(changeset, :buyer_country))

    cond do
      not country_unknown? -> fields
      blank?(Ash.Changeset.get_attribute(changeset, :buyer_address)) -> fields -- [:buyer_country]
      true -> [:buyer_address_country | fields -- [:buyer_country]]
    end
  end

  # Set by `Changes.PrepareCorrection`; an import has no such reference.
  defp corrects_stated_address?(%{context: %{invoice_reference: %{buyer_address: address}}}), do: not blank?(address)

  defp corrects_stated_address?(_changeset), do: false

  defp validations(changeset, opts) do
    validations =
      if Keyword.get(opts, :as_in_ksef?, false),
        do: [{ValidateSellerAccountForTransfer, optional?: true}],
        else: [{ValidateBuyerIdRequired, []}, {ValidateSellerAccountForTransfer, []}]

    if changeset.action_type == :create or
         not is_nil(Ash.Changeset.get_argument(changeset, :sales_invoice_items)) do
      validations ++ [{ValidateItemsNotEmpty, [field: :sales_invoice_items, source: :argument]}]
    else
      validations
    end
  end

  defp currency_errors(changeset) do
    currency = Ash.Changeset.get_attribute(changeset, :currency)

    if blank?(currency) or currency in @currencies do
      []
    else
      [
        InvalidAttribute.exception(
          field: :currency,
          message: gettext_noop("Choose a valid three-letter currency code.")
        )
      ]
    end
  end

  defp business_buyer_errors(%{context: %{shared: %{business_buyers_only?: true}}} = changeset) do
    company? = Ash.Changeset.get_attribute(changeset, :buyer_type) == :company
    tax_id = Ash.Changeset.get_attribute(changeset, :buyer_id)

    if company? and not blank?(tax_id) do
      []
    else
      [
        InvalidAttribute.exception(
          field: if(company?, do: :buyer_id, else: :buyer_type),
          message:
            gettext_noop(
              "Only business buyers with a tax ID are supported here. Use the Firmowid web app for invoices to private individuals."
            )
        )
      ]
    end
  end

  defp business_buyer_errors(_changeset), do: []

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false
end
