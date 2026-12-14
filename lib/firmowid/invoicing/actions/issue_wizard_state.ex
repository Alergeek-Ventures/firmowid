defmodule Firmowid.Invoicing.Actions.IssueWizardState do
  @moduledoc "Adapts ephemeral browser wizard fields to shared invoice preview and issuance actions."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.WizardState

  require Logger

  @invoice_fields [
    :counterparty_id,
    :buyer_type,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_pesel,
    :buyer_display_name,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_other_tax_id,
    :buyer_email,
    :buyer_phone,
    :buyer_description,
    :invoice_type,
    :ksef_invoice_kind,
    :is_reverse_charge,
    :is_cash_account,
    :currency,
    :seller_account_number,
    :sale_date,
    :due_date,
    :payment_method,
    :vat_exemption_type,
    :vat_exemption_basis,
    :invoice_note,
    :internal_note
  ]

  @impl true
  def run(input, action_opts, context) do
    opts = Ash.Context.to_opts(context)

    with {:ok, state} <- Ash.get(WizardState, input.arguments.state_id, opts),
         {:ok, state} <- Ash.load(state, [:items], opts) do
      attrs = invoice_attributes(state, input.arguments)

      if action_opts[:preview?] do
        Invoicing.preview_sales_invoice(%{invoice: attrs}, opts)
      else
        result =
          if input.arguments.draft do
            Invoicing.draft_sales_invoice(%{input: attrs}, opts)
          else
            Invoicing.issue_sales_invoice(
              %{input: attrs},
              Keyword.update(opts, :context, %{analytics_source: :wizard}, fn context ->
                Map.put(context, :analytics_source, :wizard)
              end)
            )
          end

        with {:ok, invoice} <- result do
          discard_state(state, opts)
          {:ok, invoice}
        end
      end
    end
  end

  # The invoice is already committed. Failing here would invite issuing it a second time.
  defp discard_state(state, opts) do
    case WizardState.destroy(state, opts) do
      :ok ->
        :ok

      {:error, error} ->
        Logger.warning("Issued invoice left its browser wizard state behind",
          organization_id: state.organization_id,
          error_kind: Firmowid.ErrorKind.classify(error)
        )
    end
  end

  defp invoice_attributes(state, arguments) do
    items =
      state.items
      |> Enum.sort_by(& &1.index)
      |> Enum.with_index()
      |> Enum.map(fn {item, index} ->
        item
        |> Map.take([:name, :quantity, :unit, :unit_price, :discount, :vat_rate])
        |> Map.put(:index, index)
      end)

    settlement_entries =
      Enum.map(state.settlement_entries, &Map.take(&1, [:kind, :amount, :reason]))

    state
    |> Map.take(@invoice_fields)
    |> Map.put(:sales_invoice_items, items)
    |> Map.put(:settlement_entries, settlement_entries)
    |> Map.put(:third_parties, state.third_parties)
    |> Map.put(:invoice_number, Map.get(arguments, :invoice_number))
    |> Map.put(:should_send_emails, arguments.should_send_emails)
  end
end
