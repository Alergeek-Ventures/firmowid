defmodule Firmowid.Invoicing.Actions.InvoiceFromExpected do
  @moduledoc """
  Makes an expected invoice's VAT invoice and links the two, or does neither: a draft, or with
  `issue?: true` an invoice issued today with the next number and sent to KSeF.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Numbering
  alias Firmowid.Invoicing.Services.ExpectedToInvoice
  alias Firmowid.LocalDate

  @impl true
  def run(input, action_opts, context) do
    opts =
      context
      |> Ash.Context.to_opts()
      |> Keyword.update(
        :context,
        %{warn_on_transaction_hooks?: false},
        &Map.put(&1, :warn_on_transaction_hooks?, false)
      )

    make = if action_opts[:issue?], do: &issue/2, else: &draft/2

    # An invoice left without its link would let the expected invoice be issued a second time.
    Ash.transact(
      [SalesInvoice, ExpectedInvoice],
      fn ->
        # Nobody chooses the number here, so no other issuance may take it meanwhile. Before the
        # forecast is locked, as the wizard does.
        if action_opts[:issue?], do: :ok = Numbering.lock_issuance(context.tenant)

        # Locked, so the invoice has what the forecast says once a change being saved is through.
        locked = Keyword.put(opts, :query, lock: :for_update)

        with {:ok, expected} <-
               ExpectedToInvoice.fetch(input.arguments.expected_invoice_id, locked),
             {:ok, invoice} <- make.(expected, opts),
             {:ok, _linked} <-
               Invoicing.link_expected_invoice(expected, %{sales_invoice_id: invoice.id}, opts),
             # A generic action's tool shows what it lists under `load`, but does not load it.
             {:ok, invoice} <-
               Ash.load(
                 invoice,
                 [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]],
                 opts
               ) do
          # `Ash.transact/3` wraps it in an ok tuple.
          invoice
        end
      end,
      tenant: context.tenant
    )
  end

  defp draft(expected, opts), do: Invoicing.draft_sales_invoice(%{input: ExpectedToInvoice.draft_input(expected)}, opts)

  defp issue(expected, opts) do
    [number | _] =
      Invoicing.get_next_numbers_for_series(LocalDate.today(), opts, buyer_type: expected.buyer_type)

    input = expected |> ExpectedToInvoice.draft_input() |> Map.put(:invoice_number, number)
    Invoicing.issue_sales_invoice(%{input: input, outside_ksef: false}, opts)
  end
end
