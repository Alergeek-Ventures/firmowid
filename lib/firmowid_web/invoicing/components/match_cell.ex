defmodule FirmowidWeb.Invoicing.Components.MatchCell do
  @moduledoc """
  The "Complete" status of a transaction in the list. A click tells which invoice the transaction
  paid, who linked them and what agrees, and lets the user say that it is another invoice: the
  list's view handles `unlink-match`.
  """
  use FirmowidWeb, :live_component

  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Agreement
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.SalesInvoice
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  # TODO(design-review): now the status itself opens the popover; alternative: a separate icon.
  @impl true
  def mount(socket), do: {:ok, socket |> attach_access_hook(:scope) |> assign(:matches, nil)}

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="flex w-32">
      <FirmowidUI.Components.Button.button
        id={"#{@id}-trigger"}
        type="button"
        variant="unstyled"
        aria-haspopup="dialog"
        phx-click={open(@id, @matches, @myself)}
        class="flex h-6 w-full cursor-pointer items-center justify-between rounded-md bg-moss-200 px-2 text-caps-sm font-medium text-moss-700 uppercase hover:bg-moss-300 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-600"
      >
        {gettext("Complete")}
        <.icon name="hero-check-micro" class="size-4" />
      </FirmowidUI.Components.Button.button>
      <.popover
        :if={@matches}
        id={"#{@id}-popover"}
        reference_id={"#{@id}-trigger"}
        placement="bottom-end"
        strategy="fixed"
        phx-mounted={show_popover("#{@id}-popover")}
        aria-label={gettext("Invoice matched with a transaction")}
      >
        <div class="mt-1 flex max-h-(--popover-available-height) w-88 max-w-[calc(100vw-2rem)] flex-col gap-3 overflow-y-auto overscroll-contain rounded-sm border border-grey-200 bg-white p-4 text-sm whitespace-normal shadow-small">
          <div :for={match <- @matches} class="flex flex-col gap-1">
            <p class="text-grey-700">{who(match.source)}</p>
            <FirmowidUI.Components.Link.link
              kind="unstyled"
              navigate={match.path}
              class="self-start role-card-title hover:underline"
            >
              {match.number}
            </FirmowidUI.Components.Link.link>
            <p :if={match.agreeing != []} class="text-grey-700">
              {gettext("What agrees: %{list}", list: Enum.map_join(match.agreeing, ", ", &part/1))}
            </p>
          </div>
          <FirmowidUI.Components.Button.button
            :if={@can_write}
            type="button"
            variant="outline"
            size="small"
            class="self-start"
            phx-click={
              hide_popover("#{@id}-popover") |> JS.push("unlink-match", value: %{id: @entry.id})
            }
          >
            {if match?([_], @matches),
              do: gettext("Not this invoice"),
              else: gettext("Not these invoices")}
          </FirmowidUI.Components.Button.button>
        </div>
      </.popover>
    </div>
    """
  end

  # What was read before shows at once and is read again: the link or the invoice may have changed.
  # The first time the popover shows as it mounts.
  defp open(id, matches, target) do
    js = JS.push_focus(to: "##{id}-trigger")
    js = if matches, do: show_popover(js, "#{id}-popover"), else: js
    JS.push(js, "open-match", target: target)
  end

  # The event log is read only for the row that was opened.
  @impl true
  def handle_event("open-match", _params, socket) do
    %{entry: entry, scope: scope, return_to: return_to} = socket.assigns
    match = {:transaction_match, %{transaction_id: entry.id}}

    cost =
      Ash.load!(entry.cost_invoices, [:effective_amount, :effective_seller_display_name, match], scope: scope)

    sales =
      Ash.load!(
        entry.sales_invoices,
        [:effective_amount_due, :outstanding_amount, :effective_buyer_display_name_label, match],
        scope: scope
      )

    {:noreply, assign(socket, :matches, Enum.map(cost ++ sales, &describe(&1, entry, return_to)))}
  end

  defp describe(invoice, transaction, return_to) do
    %{
      source: invoice.transaction_match[:source],
      number: ParametrizedResult.invoice_identifier(invoice) || gettext("Cost invoice"),
      path: show_path(invoice, return_to),
      agreeing: Agreement.parts(invoice, transaction)
    }
  end

  # The event log does not know how the oldest links were made.
  defp who(nil), do: gettext("Linked with the invoice")
  defp who(:manual), do: gettext("Linked by hand with the invoice")
  defp who(_automatic), do: gettext("Firmowid linked it with the invoice")

  defp part(:total), do: pgettext("what agrees", "amount")
  defp part(:party), do: pgettext("what agrees", "counterparty")
  defp part(:number), do: pgettext("what agrees", "number in the title")

  defp show_path(%CostInvoice{} = invoice, return_to), do: Navigation.cost_invoice_show_path(invoice, return_to)

  defp show_path(%SalesInvoice{} = invoice, return_to), do: Navigation.sales_invoice_show_path(invoice, return_to)
end
