defmodule Firmowid.Invoicing.Actions.DraftInvoiceFromExpected do
  @moduledoc "Saves an expected invoice as a draft and links the two, or does neither."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.ExpectedToInvoice

  @impl true
  def run(input, _action_opts, context) do
    opts =
      context
      |> Ash.Context.to_opts()
      |> Keyword.update(
        :context,
        %{warn_on_transaction_hooks?: false},
        &Map.put(&1, :warn_on_transaction_hooks?, false)
      )

    # An invoice left without its link would let the expected invoice be issued a second time.
    Ash.transact(
      [SalesInvoice, ExpectedInvoice],
      fn ->
        with {:ok, expected} <- ExpectedToInvoice.fetch(input.arguments.expected_invoice_id, opts),
             {:ok, invoice} <-
               Invoicing.draft_sales_invoice(
                 %{input: ExpectedToInvoice.draft_input(expected)},
                 opts
               ),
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
end
