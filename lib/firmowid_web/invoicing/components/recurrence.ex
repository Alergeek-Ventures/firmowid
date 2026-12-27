defmodule FirmowidWeb.Invoicing.Components.Recurrence do
  @moduledoc "How a recurring invoice is described: its rhythm, and its occurrences with their state."
  use FirmowidWeb, :html

  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.LocalDate
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  # What `occurrence_list/1` reads of an occurrence.
  @loads [sales_invoice: [:amount_due, :reconciliation_status]]

  @doc "The loads the occurrences of `occurrence_list/1` need."
  @spec loads() :: list()
  def loads, do: @loads

  @doc "The rhythms as select options."
  @spec rhythm_options() :: [{String.t(), atom()}]
  def rhythm_options, do: Enum.map([:monthly, :quarterly, :yearly], &{rhythm_label(&1), &1})

  @doc "How often the invoice repeats."
  @spec rhythm_label(:monthly | :quarterly | :yearly) :: String.t()
  def rhythm_label(:monthly), do: gettext("Every month")
  def rhythm_label(:quarterly), do: gettext("Every quarter")
  def rhythm_label(:yearly), do: gettext("Every year")

  @doc "The days of issue as select options."
  @spec day_options() :: [{String.t(), 1..31}]
  def day_options, do: Enum.map(1..31, &{day_label(&1), &1})

  defp day_label(31), do: gettext("Last day of the month")
  defp day_label(day), do: gettext("Day %{day}", day: day)

  @doc "The whole rhythm in one line, such as \"Every month, day 1, no end date\"."
  @spec summary(%{
          :rhythm => atom(),
          :issue_day => 1..31,
          :ends_on => Date.t() | nil,
          :automatic_from => Date.t() | nil,
          optional(any()) => any()
        }) :: String.t()
  def summary(%{rhythm: rhythm, issue_day: day, ends_on: ends_on} = cycle) do
    ending =
      if ends_on,
        do: gettext("until %{date}", date: full_date(ends_on)),
        else: gettext("no end date")

    automatic = if cycle.automatic_from, do: [gettext("issued automatically")], else: []

    Enum.join([rhythm_label(rhythm), String.downcase(day_label(day)), ending] ++ automatic, ", ")
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :automatic?, :boolean, required: true

  @doc "The choice between seeing each invoice first and having it issued automatically."
  def issuing_choice(assigns) do
    ~H"""
    <fieldset id={@id} class="grid gap-3 sm:grid-cols-2">
      <legend class="sr-only">{gettext("Issuing the next invoices")}</legend>
      <label
        :for={
          {value, checked?, label, description} <- [
            {"false", !@automatic?, gettext("Show me first"),
             gettext("On its day it waits in the inbox.")},
            {"true", @automatic?, gettext("Issue automatically"),
             gettext("It goes straight to KSeF. Only a correction can fix a mistake.")}
          ]
        }
        class="flex cursor-pointer items-start gap-3 rounded-sm border border-grey-200 p-3 has-checked:border-grey-900"
      >
        <input
          type="radio"
          id={"#{@id}-#{value}"}
          name={@name}
          value={value}
          checked={checked?}
          class="mbs-0.5 size-4 shrink-0 cursor-pointer appearance-none rounded-full border-2 border-grey-300 bg-white checked:border-5 checked:border-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-900"
        />
        <span class="flex flex-col gap-0.5 text-sm">
          <span class="font-medium text-grey-900">{label}</span>
          <span class="text-grey-600">{description}</span>
        </span>
      </label>
    </fieldset>
    """
  end

  @doc "A day without its year, as the occurrences of the coming months are listed."
  @spec short_date(Date.t()) :: String.t()
  def short_date(date), do: TimeFormatter.format_date(date, "d MMMM")

  @doc "A day with its year."
  @spec full_date(Date.t()) :: String.t()
  def full_date(date), do: TimeFormatter.format_date(date, "d MMMM y")

  @doc "Where an occurrence stands, in a word or two."
  @spec occurrence_status(ExpectedInvoice.t()) :: String.t()
  def occurrence_status(%{sales_invoice: %{invoice_number: nil}}), do: gettext("Invoice draft")
  def occurrence_status(%{sales_invoice: %{reconciliation_status: :matched}}), do: gettext("Paid")
  def occurrence_status(%{sales_invoice: %{}}), do: gettext("Issued")
  def occurrence_status(%{skipped_at: %DateTime{}}), do: gettext("Skipped")

  def occurrence_status(occurrence) do
    cond do
      due?(occurrence) -> gettext("To be issued")
      occurrence.edited_at -> gettext("Changed manually")
      true -> gettext("Forecast")
    end
  end

  @doc "Whether the day a forecast is planned for has come."
  @spec due?(ExpectedInvoice.t()) :: boolean()
  def due?(expected), do: not Date.after?(expected.issue_date, LocalDate.today())

  @doc "The latest issued occurrences and every one still to come."
  @spec recent([ExpectedInvoice.t()], pos_integer()) :: [ExpectedInvoice.t()]
  def recent(occurrences, closed) do
    {open, done} = Enum.split_with(occurrences, &Occurrences.open?/1)
    Enum.sort_by(Enum.take(done, -closed) ++ open, & &1.period, Date)
  end

  attr :id, :string, required: true
  attr :occurrences, :list, required: true
  attr :current_id, :string, default: nil, doc: "the occurrence whose page this is"

  @doc "Lists the occurrences of a cycle, each a link to its invoice or forecast."
  def occurrence_list(assigns) do
    ~H"""
    <ul id={@id} class="-mx-3 flex flex-col text-sm">
      <li :for={occurrence <- @occurrences}>
        <FirmowidUI.Components.Link.link
          kind="unstyled"
          navigate={occurrence_path(occurrence)}
          aria-current={occurrence.id == @current_id && "page"}
          class={[
            "grid min-h-11 grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] items-center gap-3 rounded-sm px-3 text-grey-900 transition-colors duration-150 ease-out hover:bg-grey-100",
            occurrence.id == @current_id && "bg-grey-100 font-medium"
          ]}
        >
          <span>{short_date(occurrence.issue_date)}</span>
          <span class="font-normal text-grey-600">{occurrence_status(occurrence)}</span>
          <span class="tabular-nums">{Money.to_string!(amount(occurrence))}</span>
        </FirmowidUI.Components.Link.link>
      </li>
    </ul>
    """
  end

  defp occurrence_path(%{sales_invoice: %{invoice_number: nil} = draft}), do: Navigation.sales_invoice_edit_path(draft)

  defp occurrence_path(%{sales_invoice: %{} = invoice}), do: Navigation.sales_invoice_show_path(invoice)

  defp occurrence_path(occurrence), do: Navigation.expected_invoice_show_path(occurrence)

  defp amount(%{sales_invoice: %{amount_due: %Money{} = amount}}), do: amount
  defp amount(occurrence), do: occurrence.amount
end
