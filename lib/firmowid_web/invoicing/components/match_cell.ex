defmodule FirmowidWeb.Invoicing.Components.MatchCell do
  @moduledoc """
  The "Complete" status of a transaction in the list. A click tells which invoice the transaction
  paid, who linked them and what agrees, and lets the user say that it is another invoice.
  """
  use FirmowidWeb, :live_component

  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias FirmowidWeb.Invoicing.Utilities.Navigation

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
        phx-click={
          JS.push_focus(to: "##{@id}-trigger")
          |> then(fn js ->
            if @matches,
              do: show_popover(js, "#{@id}-popover"),
              else: JS.push(js, "open-match", target: @myself)
          end)
        }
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
      >
        <div class="mt-1 flex w-88 max-w-[calc(100vw-2rem)] flex-col gap-3 rounded-sm border border-grey-200 bg-white p-4 text-sm whitespace-normal shadow-small">
          <div :for={match <- @matches} class="flex flex-col gap-1">
            <p class="text-grey-700">{match.who}</p>
            <FirmowidUI.Components.Link.link
              kind="unstyled"
              navigate={match.path}
              class="self-start role-card-title hover:underline"
            >
              {match.number}
            </FirmowidUI.Components.Link.link>
            <p :if={match.why} class="text-grey-700">{match.why}</p>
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
            To nie ta faktura
          </FirmowidUI.Components.Button.button>
        </div>
      </.popover>
    </div>
    """
  end

  # The event log is read only for the row that was opened.
  @impl true
  def handle_event("open-match", _params, socket) do
    %{entry: entry, scope: scope} = socket.assigns
    match = [transaction_match: %{transaction_id: entry.id}]

    cost =
      Ash.load!(entry.cost_invoices, [:effective_amount, :effective_seller_display_name | match], scope: scope)

    sales =
      Ash.load!(
        entry.sales_invoices,
        [:effective_amount_due, :effective_buyer_display_name_label | match],
        scope: scope
      )

    {:noreply, assign(socket, :matches, Enum.map(cost ++ sales, &describe(&1, entry)))}
  end

  defp describe(invoice, transaction) do
    %{
      who: who(invoice.transaction_match),
      number: number(invoice),
      path: path(invoice),
      why: why(invoice, transaction)
    }
  end

  defp who(%{source: :manual}), do: "Połączone ręcznie z fakturą"
  defp who(%{source: _automatic}), do: "Firmowid połączył sam z fakturą"
  defp who(nil), do: "Połączone z fakturą"

  # What agrees, in the order in which a person would check it.
  defp why(invoice, transaction) do
    agreeing =
      Enum.filter(
        [
          Money.equal?(Money.abs(amount(invoice)), Money.abs(transaction.amount)) && "kwota",
          same_party?(party(invoice), transaction.counterparty_name) && "kontrahent",
          number_in_title?(number(invoice), transaction.remittance_information_unstructured) &&
            "numer w tytule"
        ],
        & &1
      )

    case agreeing do
      [] -> nil
      [one] -> "Zgadza się #{one}."
      many -> "Zgadza się #{many |> Enum.drop(-1) |> Enum.join(", ")} i #{List.last(many)}."
    end
  end

  defp same_party?(invoice_party, transfer_party) do
    invoice_party = CounterpartyDetection.normalize_name(invoice_party)
    transfer_party = CounterpartyDetection.normalize_name(transfer_party)

    invoice_party != nil and transfer_party != nil and
      String.contains?(transfer_party, invoice_party)
  end

  defp number_in_title?(number, title) when is_binary(number) and is_binary(title),
    do: String.contains?(letters_and_digits(title), letters_and_digits(number))

  defp number_in_title?(_number, _title), do: false

  defp letters_and_digits(text), do: text |> String.upcase() |> String.replace(~r/[^\p{L}\p{N}]/u, "")

  defp amount(%CostInvoice{} = invoice), do: invoice.effective_amount
  defp amount(%SalesInvoice{} = invoice), do: invoice.effective_amount_due

  defp party(%CostInvoice{} = invoice), do: invoice.effective_seller_display_name
  defp party(%SalesInvoice{} = invoice), do: invoice.effective_buyer_display_name_label

  defp number(%CostInvoice{invoice_identifier: number}), do: number
  defp number(%SalesInvoice{invoice_number: number}), do: number

  defp path(%CostInvoice{} = invoice), do: Navigation.cost_invoice_show_path(invoice)
  defp path(%SalesInvoice{} = invoice), do: Navigation.sales_invoice_show_path(invoice)
end
