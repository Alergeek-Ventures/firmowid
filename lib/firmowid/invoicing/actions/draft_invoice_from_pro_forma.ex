defmodule Firmowid.Invoicing.Actions.DraftInvoiceFromProForma do
  @moduledoc "Saves a pro forma's VAT invoice as a draft and links the two, or does neither."
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.ProFormaToInvoice

  @impl true
  def run(input, _action_opts, context) do
    dates = Map.take(input.arguments, [:sale_date, :due_date])

    opts =
      context
      |> Ash.Context.to_opts()
      |> Keyword.update(
        :context,
        %{warn_on_transaction_hooks?: false},
        &Map.put(&1, :warn_on_transaction_hooks?, false)
      )

    # An invoice left without its link would let the pro forma get a second one.
    Ash.transact(
      [SalesInvoice, ProFormaInvoice],
      fn ->
        with {:ok, pro_forma} <- ProFormaToInvoice.fetch(input.arguments.pro_forma_id, opts),
             draft = ProFormaToInvoice.draft_input(pro_forma, dates),
             {:ok, invoice} <- Invoicing.draft_sales_invoice(%{input: draft}, opts),
             {:ok, _linked} <-
               Invoicing.link_pro_forma_invoice(pro_forma, %{sales_invoice_id: invoice.id}, opts),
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
