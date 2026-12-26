defmodule FirmowidWeb.Settings.Components.InvoiceNumbering do
  @moduledoc """
  The card of the company settings with the format of the numbers suggested for new invoices, see
  `Firmowid.Invoicing.SalesInvoice.Numbering.new_invoice_format/3`.

  The company shows a format by a sample number, or leaves it to its latest invoice. The card
  shows the numbers the next invoices would get with what the form holds, before it is saved.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.LocalDate
  alias FirmowidWeb.Settings.Components.Helpers

  @impl true
  def mount(socket), do: {:ok, attach_access_hook(socket, :scope)}

  @impl true
  def update(%{scope: scope} = assigns, socket) do
    socket = assign(socket, assigns)

    # Read once by the card itself: the page keeps the organization as it was before a save here.
    if socket.assigns[:form],
      do: {:ok, socket},
      else: {:ok, assign_form(socket, Core.get_organization!(scope.tenant, scope: scope))}
  end

  @impl true
  def handle_event("validate", %{"numbering" => params}, socket) do
    form = AshPhoenix.Form.validate(socket.assigns.form.source, params)
    {:noreply, socket |> assign(:form, to_form(form)) |> assign_upcoming_numbers()}
  end

  def handle_event("save", %{"numbering" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form.source, params: params) do
      {:ok, organization} ->
        LiveToast.send_toast(:success, gettext("Changes saved."))
        {:noreply, assign_form(socket, organization)}

      {:error, form} ->
        {:noreply, socket |> assign(:form, to_form(form)) |> assign_upcoming_numbers()}
    end
  end

  defp assign_form(socket, organization) do
    form =
      AshPhoenix.Form.for_update(organization, :set_invoice_numbering,
        as: "numbering",
        scope: socket.assigns.scope
      )

    socket |> assign(:form, to_form(form)) |> assign_upcoming_numbers()
  end

  defp assign_upcoming_numbers(socket) do
    settings =
      Map.new(
        [
          :invoice_number_example,
          :separate_individual_numbering,
          :individual_invoice_number_example,
          :stripe_invoice_number_example
        ],
        &{&1, Ash.Changeset.get_attribute(socket.assigns.form.source.source, &1)}
      )

    upcoming = fn buyer_type ->
      Invoicing.upcoming_sales_invoice_numbers(
        LocalDate.today(),
        settings,
        [scope: socket.assigns.scope],
        buyer_type: buyer_type
      )
    end

    assign(socket,
      separate?: settings.separate_individual_numbering,
      upcoming_numbers: upcoming.(:company),
      upcoming_individual_numbers: upcoming.(:individual)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id="numery-faktur" class="@container/numbers rounded-md bg-white p-5">
      <.form
        for={@form}
        id="invoice-numbering-form"
        phx-change="validate"
        phx-submit="save"
        phx-target={@myself}
        class="flex flex-col gap-5"
      >
        <div class="flex flex-wrap items-start justify-between gap-x-8 gap-y-4">
          <div class="flex max-w-xl flex-col gap-2">
            <h2 class="role-tile-title">{gettext("Invoice numbers")}</h2>
            <p class="text-sm role-secondary">
              {gettext(
                "Enter a sample number and new invoices will continue its format. It is only a suggestion: you can change the number on every invoice."
              )}
            </p>
          </div>
          <.switch
            field={@form[:separate_individual_numbering]}
            label={gettext("Separate numbers for private persons")}
            color="teal"
          />
        </div>
        <div class="@3xl/numbers:grid @3xl/numbers:grid-cols-[auto_minmax(0,1.5fr)_repeat(3,minmax(0,1fr))] @3xl/numbers:gap-x-6">
          <div
            aria-hidden="true"
            class="hidden border-be border-grey-200 pbe-2 role-table-header @3xl/numbers:col-span-5 @3xl/numbers:grid @3xl/numbers:grid-cols-subgrid"
          >
            <span class="col-start-2">{gettext("Sample number")}</span>
            <span :for={{date, _numbers} <- @upcoming_numbers}>
              {Helpers.month_label(date, "LLLL y")}
            </span>
          </div>
          <.format_row
            field={@form[:invoice_number_example]}
            label={if @separate?, do: gettext("Companies"), else: gettext("All invoices")}
            upcoming_numbers={@upcoming_numbers}
          />
          <.format_row
            :if={@separate?}
            field={@form[:individual_invoice_number_example]}
            label={gettext("Private individuals")}
            upcoming_numbers={@upcoming_individual_numbers}
          />
        </div>
        <div class="flex flex-wrap items-center justify-between gap-x-8 gap-y-4">
          <p class="text-sm role-secondary">
            {gettext("The next numbers are a simulation with two invoices a month.")}
          </p>
          <.button
            type="submit"
            variant="success"
            size="small"
            class="ms-auto"
            phx-disable-with={pgettext("settings", "Saving...")}
          >
            {gettext("Save changes")}
          </.button>
        </div>
      </.form>
    </section>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :upcoming_numbers, :list, required: true

  # A row of the table of formats; in a narrower card its cells stack.
  defp format_row(assigns) do
    ~H"""
    <div class="grid gap-x-6 gap-y-2 border-be border-grey-200 py-4 @max-3xl/numbers:nth-2:pbs-0 @xl/numbers:grid-cols-2 @xl/numbers:items-baseline @3xl/numbers:col-span-5 @3xl/numbers:grid-cols-subgrid">
      <label
        for={@field.id}
        class="role-label @xl/numbers:col-span-2 @3xl/numbers:col-span-1"
      >
        {@label}<span class="sr-only">: {gettext("Sample number")}</span>
      </label>
      <.input
        field={@field}
        type="text"
        placeholder={gettext("As on the latest invoice")}
        autocomplete="off"
        phx-debounce="300"
        input_class="w-full"
      />
      <Helpers.upcoming_numbers
        :if={@field.errors == []}
        id={"#{@field.id}-next"}
        months={@upcoming_numbers}
      />
    </div>
    """
  end
end
