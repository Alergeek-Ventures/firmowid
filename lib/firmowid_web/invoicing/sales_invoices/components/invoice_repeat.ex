defmodule FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceRepeat do
  @moduledoc "The creator's choice of repeating the invoice, with the invoices it will bring."
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidWeb.Billing.Components.PlanNotice
  import FirmowidWeb.DesignSystem.Components.CoreComponents

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.LocalDate
  alias FirmowidWeb.Invoicing.Components.Recurrence
  alias Phoenix.HTML.Form

  @doc "Whether the form asks for a cycle the company's plan does not include."
  @spec locked?(Form.t(), map()) :: boolean()
  def locked?(form, organization),
    do: rhythm(form) != nil and not PlanCatalog.includes?(organization.billing_plan, :expected_invoices)

  attr :form, Form, required: true
  attr :invoice, :map, required: true
  attr :current_org, :map, required: true
  attr :current_user, :map, required: true

  def invoice_repeat(assigns) do
    assigns =
      assign(assigns,
        rhythm: rhythm(assigns.form),
        locked?: locked?(assigns.form, assigns.current_org)
      )

    ~H"""
    <section id="invoice-repeat" class="flex flex-col gap-6" aria-labelledby="invoice-repeat-label">
      <h2 id="invoice-repeat-label" class="text-grey-700">{gettext("Repeating")}</h2>
      <.radio_group field={rhythm_field(@form)} size="big" aria-labelledby="invoice-repeat-label">
        <:radio value="">{gettext("One-off")}</:radio>
        <:radio value="monthly">{Recurrence.rhythm_label(:monthly)}</:radio>
        <:radio value="quarterly">{Recurrence.rhythm_label(:quarterly)}</:radio>
        <:radio value="yearly">{Recurrence.rhythm_label(:yearly)}</:radio>
      </.radio_group>

      <div :if={@locked?} class="flex flex-col items-start gap-3">
        <.plan_notice
          id="invoice-repeat-plan"
          feature={:expected_invoices}
          size="small"
          class="w-full bg-white"
          current_org={@current_org}
          current_user={@current_user}
        />
        <.button id="invoice-repeat-once" type="button" variant="outline" phx-click="repeat_once">
          {gettext("Issue it as one-off")}
        </.button>
      </div>

      <.cycle :if={@rhythm && !@locked?} form={@form} invoice={@invoice} rhythm={@rhythm} />
    </section>
    """
  end

  attr :draft, :map, required: true

  @doc "Says at the last step that issuing the invoice starts a cycle."
  def cycle_note(assigns) do
    ~H"""
    <p :if={starts_cycle?(@draft)} id="invoice-repeat-note" class="mt-2 text-sm text-grey-700">
      {gettext("The invoice will repeat: %{rhythm}.",
        rhythm:
          Recurrence.summary(%{
            rhythm: @draft.repeat_rhythm,
            issue_day: @draft.repeat_day || LocalDate.today().day,
            ends_on: @draft.repeat_until,
            automatic_from: if(@draft.repeat_automatically, do: LocalDate.today())
          })
      )}
    </p>
    """
  end

  defp starts_cycle?(draft),
    do: draft.repeat_rhythm != nil and draft.ksef_invoice_kind == :vat and is_nil(draft.expected_invoice_id)

  attr :form, Form, required: true
  attr :invoice, :map, required: true
  attr :rhythm, :atom, required: true

  defp cycle(assigns) do
    today = LocalDate.today()
    names = Enum.map(assigns.invoice.items, & &1.name)
    marked = Enum.map(names, &MonthInName.mark(&1, today))

    cycle = %{
      rhythm: assigns.rhythm,
      issue_day: AshPhoenix.Form.value(assigns.form.source, :repeat_day) || today.day,
      issue_date: today,
      ends_on: AshPhoenix.Form.value(assigns.form.source, :repeat_until)
    }

    moves? =
      AshPhoenix.Form.value(assigns.form.source, :repeat_moves_month) not in [false, "false"]

    dates = cycle |> cast() |> planned_dates()

    assigns =
      assign(assigns,
        today: today,
        month?: marked != names,
        amount: amount(assigns.invoice),
        planned:
          for date <- dates do
            {date, Enum.map_join(if(moves?, do: marked, else: names), ", ", &MonthInName.fill(&1, date))}
          end
      )

    ~H"""
    <div class="flex flex-wrap items-start gap-4">
      <.input
        field={@form[:repeat_day]}
        type="select"
        label={gettext("Day of issue")}
        options={Recurrence.day_options()}
        value={@form[:repeat_day].value || @today.day}
        container_class="w-full sm:w-60"
      />
      <div class="flex w-full flex-col gap-1.5 sm:w-60">
        <.input
          field={@form[:repeat_until]}
          type="date"
          label={gettext("Last invoice by")}
          min={@today}
          aria-describedby="invoice-repeat-until-hint"
          class="w-full"
        />
        <p id="invoice-repeat-until-hint" class="text-sm text-grey-600">
          {gettext("Leave empty to repeat without an end.")}
        </p>
      </div>
    </div>
    <.switch
      :if={@month?}
      field={@form[:repeat_moves_month]}
      color="teal"
      label={gettext("Change the month in the item name with each invoice")}
      class="self-start text-sm"
    />

    <ul id="invoice-repeat-planned" class="grid gap-2 sm:grid-cols-2 lg:grid-cols-4">
      <li
        :for={{{date, name}, index} <- Enum.with_index(@planned)}
        class={[
          "flex min-w-0 flex-col gap-1 rounded-sm px-3.5 py-3 text-sm",
          if(index == 0, do: "bg-teal-200", else: "border border-dashed border-grey-300")
        ]}
      >
        <span class="text-xs text-grey-700">
          {if(index == 0, do: gettext("This invoice"), else: gettext("Forecast"))}
        </span>
        <span class="font-medium text-grey-900">{Recurrence.full_date(date)}</span>
        <span class="truncate text-grey-700" title={name}>{name}</span>
        <span class="text-grey-900 tabular-nums">{Money.to_string!(@amount)}</span>
      </li>
    </ul>
    <p class="max-w-prose text-sm text-grey-600">
      {gettext(
        "Forecasts appear on the invoice list three months ahead, and you can change each one."
      )}
    </p>
    <Recurrence.issuing_choice
      id="invoice-repeat-issuing"
      name={@form[:repeat_automatically].name}
      automatic?={@form[:repeat_automatically].value in [true, "true"]}
    />
    """
  end

  # The form holds what was typed; a value it cannot use shows no invoices rather than wrong ones.
  defp cast(cycle) do
    with {:ok, day} when day in 1..31 <- Ash.Type.cast_input(:integer, cycle.issue_day),
         {:ok, ends_on} <- Ash.Type.cast_input(:date, blank_to_nil(cycle.ends_on)) do
      %{cycle | issue_day: day, ends_on: ends_on}
    else
      _invalid -> nil
    end
  end

  defp planned_dates(nil), do: []

  defp planned_dates(cycle), do: cycle |> Schedule.first_periods(4) |> Enum.map(&Schedule.date(cycle, &1))

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  # "One-off" is no rhythm at all, which the radio of an empty value stands for.
  defp rhythm_field(form), do: %{form[:repeat_rhythm] | value: rhythm(form) || ""}

  defp rhythm(form) do
    case to_string(AshPhoenix.Form.value(form.source, :repeat_rhythm)) do
      "monthly" -> :monthly
      "quarterly" -> :quarterly
      "yearly" -> :yearly
      _once -> nil
    end
  end

  defp amount(invoice) do
    Enum.reduce(invoice.settlement_entries, invoice.amount, fn entry, amount ->
      change = Money.new(invoice.currency, entry.amount)
      if entry.kind == :charge, do: Money.add!(amount, change), else: Money.sub!(amount, change)
    end)
  end
end
