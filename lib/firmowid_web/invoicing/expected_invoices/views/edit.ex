defmodule FirmowidWeb.Invoicing.ExpectedInvoices.Views.Edit do
  @moduledoc "Changes one expected invoice; the other occurrences of its cycle stay as they are."
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.Invoicing.FormHelpers, only: [error_text: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias FirmowidWeb.Invoicing.ExpectedInvoices.Components.PlannedInvoiceForm
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    scope = socket.assigns.ash_scope

    with {:ok, expected} <-
           Invoicing.get_expected_invoice(id,
             scope: scope,
             load: [:buyer_display_name_label, :is_open]
           ),
         true <- Ash.can?({expected, :link_invoice}, scope) do
      if expected.is_open do
        params =
          expected
          |> PlannedInvoiceForm.params()
          |> Map.put("issue_date", Date.to_iso8601(expected.issue_date))

        {:ok,
         assign(socket,
           page_title: gettext("Change the forecast"),
           no_padding: true,
           expected: expected,
           bank_accounts: Finances.list_bank_accounts!(scope: scope),
           params: params,
           amount: expected.amount,
           error: nil
         )}
      else
        {:ok, push_navigate(socket, to: Navigation.expected_invoice_show_path(expected))}
      end
    else
      _missing_or_forbidden -> raise Ecto.NoResultsError, queryable: ExpectedInvoice
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="expected-invoice-edit" class="flex max-w-4xl flex-col gap-6 px-4 pt-8 pb-12 lg:px-8">
      <header class="flex flex-col gap-1">
        <nav
          class="flex items-center gap-1.5 text-sm text-grey-600"
          aria-label={gettext("Breadcrumb")}
        >
          <.link
            kind="unstyled"
            navigate={Navigation.expected_invoice_show_path(@expected)}
            class="font-medium text-grey-700 hover:text-grey-900"
          >
            {@expected.buyer_display_name_label}
          </.link>
        </nav>
        <h1 class="text-3xl/tight font-bold text-grey-900 max-lg:text-2xl/tight">
          {gettext("Change the forecast")}
        </h1>
        <p :if={@expected.recurring_invoice_id} class="text-sm text-grey-600">
          {gettext("You change only this invoice. The rest of the cycle stays as it is.")}
        </p>
      </header>

      <form
        id="expected-invoice-form"
        phx-change="validate"
        phx-submit="save"
        class="flex flex-col gap-6"
      >
        <div class="flex flex-col gap-6 rounded-sm bg-white p-4 sm:p-6">
          <div class="grid gap-4 sm:grid-cols-3">
            <.input
              id="expected-invoice-issue-date"
              name="form[issue_date]"
              type="date"
              value={@params["issue_date"]}
              label={gettext("Planned issue date")}
              required
            />
            <PlannedInvoiceForm.payment
              params={@params}
              planned={@expected}
              bank_accounts={@bank_accounts}
            />
          </div>
          <PlannedInvoiceForm.items
            params={@params}
            planned={@expected}
            show_vat={@current_org.is_vat_payer}
          />
          <PlannedInvoiceForm.note params={@params} />
        </div>
        <.alert :if={@error} id="expected-invoice-error" tone="danger">{@error}</.alert>
        <div class="flex flex-wrap items-center justify-end gap-3">
          <p class="mr-auto text-sm text-grey-600">
            {pgettext("sales invoice settlement", "Amount due")}
            <span
              id="expected-invoice-amount"
              class="ml-2 text-lg font-medium text-grey-900 tabular-nums"
            >
              {Money.to_string!(@amount)}
            </span>
          </p>
          <.link
            kind="button"
            variant="outline"
            navigate={Navigation.expected_invoice_show_path(@expected)}
          >
            {gettext("Cancel")}
          </.link>
          <.button
            id="save-expected-invoice"
            type="submit"
            variant="primary"
            accent="teal"
            phx-disable-with={gettext("Saving...")}
          >
            {gettext("Save changes")}
          </.button>
        </div>
      </form>
    </div>
    """
  end

  @impl true
  def handle_event("validate", %{"form" => submitted}, socket),
    do: {:noreply, preview(socket, PlannedInvoiceForm.merge(socket.assigns.params, submitted))}

  def handle_event("add_item", _params, socket),
    do: {:noreply, assign(socket, :params, PlannedInvoiceForm.add_item(socket.assigns.params))}

  def handle_event("remove_item", %{"index" => index}, socket) do
    params = PlannedInvoiceForm.remove_item(socket.assigns.params, String.to_integer(index))
    {:noreply, preview(socket, params)}
  end

  def handle_event("save", %{"form" => submitted}, socket) do
    params = PlannedInvoiceForm.merge(socket.assigns.params, submitted)
    {input, cleared} = to_input(params)

    case Invoicing.update_expected_invoice(socket.assigns.expected, input,
           scope: socket.assigns.ash_scope,
           private_arguments: %{cleared: cleared}
         ) do
      {:ok, expected} ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The forecast was changed."))
         |> push_navigate(to: Navigation.expected_invoice_show_path(expected))}

      {:error, error} ->
        {:noreply, assign(socket, params: params, error: error_text(error))}
    end
  end

  # The amount an invoice with this data would have, or why there can be none.
  defp preview(socket, params) do
    {input, cleared} = to_input(params)

    changeset =
      Invoicing.changeset_to_update_expected_invoice(socket.assigns.expected, input,
        scope: socket.assigns.ash_scope,
        private_arguments: %{cleared: cleared}
      )

    if changeset.valid?,
      do:
        assign(socket,
          params: params,
          error: nil,
          amount: Ash.Changeset.get_attribute(changeset, :amount)
        ),
      else: assign(socket, params: params, error: error_text(changeset.errors))
  end

  defp to_input(params) do
    {input, cleared} = PlannedInvoiceForm.to_input(params)
    {Map.put(input, :issue_date, params["issue_date"]), cleared}
  end
end
