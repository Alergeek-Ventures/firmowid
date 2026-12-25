defmodule FirmowidWeb.Management.Components.ProjectReportHtml do
  @moduledoc "A project's monthly hours for the client: the preview page and the document of the PDF."
  use FirmowidWeb, :html

  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Cldr.Number
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Management.Utilities.Navigation

  @doc "The preview: what the administrator should know before sending, and the document below."
  def show(assigns) do
    ~H"""
    <main
      id="project-report"
      class="flex min-h-full flex-col gap-6 bg-grey-100 px-4 py-8 max-sm:py-4 print:block print:bg-white print:p-0"
    >
      <section
        aria-labelledby="project-report-preview"
        class="mx-auto flex w-full max-w-[210mm] flex-col gap-4 print:hidden"
      >
        <div class="flex items-start justify-between gap-8 max-sm:flex-col max-sm:gap-4">
          <div class="max-w-prose">
            <h2 id="project-report-preview" class="role-section">
              {gettext("Preview of the client report")}
            </h2>
            <p class="mt-1 text-sm text-grey-700">
              <%= if @tasks == [] do %>
                {gettext("No sessions in this project this month")}
              <% else %>
                {gettext(
                  "The report has no column with employees, rates or costs. Task names are copied from the sessions as the team typed them, so they may contain names or internal remarks. Read them before sending."
                )}
              <% end %>
            </p>
          </div>
          <.link
            :if={@tasks != []}
            id="project-report-pdf"
            kind="button"
            variant="special"
            redirect={Navigation.project_report_pdf_path(@project.id, %{miesiac: @month})}
            class="shrink-0"
          >
            <Lucideicons.cloud_download aria-hidden="true" /> {gettext("Download PDF")}
          </.link>
        </div>
        <.alert :if={@running_sessions > 0}>
          {ngettext(
            "%{count} session is still running and is not in the report. Stop it to include it.",
            "%{count} sessions are still running and are not in the report. Stop them to include them.",
            @running_sessions
          )}
        </.alert>
        <.alert :if={@current_month? and @tasks != []}>
          {gettext("The month is still running. The report covers the sessions finished so far.")}
        </.alert>
        <.alert :if={is_nil(@project.counterparty) and @tasks != []}>
          {gettext("The project has no client, so the report does not name one.")}
          <.link
            kind="text"
            redirect={~p"/zarzadzanie/projekty/#{@project.id}/edycja"}
            class="text-sm"
          >
            {gettext("Assign a client in the project's settings.")}
          </.link>
        </.alert>
      </section>
      <div
        :if={@tasks != []}
        id="project-report-document"
        class="document-lines mx-auto min-h-[297mm] w-full max-w-[210mm] bg-white p-16 text-black max-sm:min-h-0 max-sm:p-4 print:min-h-0 print:max-w-none print:p-0"
      >
        <.document {assigns} />
      </div>
    </main>
    """
  end

  @doc """
  The document as Gotenberg renders it. The page margins carry the page numbers and, after the first
  page, what the document is; the browser repeats the table's header by itself.
  """
  def pdf(assigns) do
    # The texts around the two numbers, which only the browser knows.
    [before_page, before_pages, after_pages] =
      "Page %{page} of %{pages}"
      |> gettext(page: "|", pages: "|")
      |> String.split("|")
      |> Enum.map(&css_string/1)

    assigns =
      Map.merge(assigns, %{
        before_page: before_page,
        before_pages: before_pages,
        after_pages: after_pages,
        parties: css_string("#{assigns.organization.name} · #{assigns.project.name}"),
        month_name: css_string(TimeFormatter.format_date(assigns.month, "LLLL y"))
      })

    ~H"""
    <style>
      @page {
        font: 11px Geist, sans-serif;
        color: #4e4e4e;
        @top-left { content: "<%= @parties %>"; width: 80%; }
        @top-right { content: "<%= @month_name %>"; white-space: nowrap; }
        @bottom-right { content: "<%= @before_page %>" counter(page) "<%= @before_pages %>" counter(pages) "<%= @after_pages %>"; }
      }
      @page :first {
        @top-left { content: none; }
        @top-right { content: none; }
      }
    </style>
    <.document {assigns} />
    """
  end

  defp document(assigns) do
    ~H"""
    <header>
      <h1 class="text-2xl font-medium">{gettext("Statement of hours worked")}</h1>
      <p class="mt-3 text-sm">
        {gettext("Period: %{from} – %{to}",
          from: TimeFormatter.format_date(@month),
          to: @month |> Date.end_of_month() |> TimeFormatter.format_date()
        )}
      </p>
      <p class="mt-1 text-sm">
        {gettext("Prepared on: %{date}", date: TimeFormatter.format_date(@prepared_on))}
      </p>
    </header>

    <dl class="mt-8 grid grid-cols-2 gap-x-8 gap-y-6 text-sm">
      <.party label={pgettext("hours report", "Contractor")} name={@organization.name}>
        {gettext("NIP %{nip}", nip: @organization.nip)}
      </.party>
      <.party
        :if={@project.counterparty}
        label={pgettext("project", "Client")}
        name={@project.counterparty.full_name || @project.counterparty.display_label}
      >
        <%= if nip = nip(@project.counterparty) do %>
          {gettext("NIP %{nip}", nip: nip)}
        <% end %>
      </.party>
      <.party label={gettext("Project")} name={@project.name} />
    </dl>

    <table class="mt-8 w-full text-sm">
      <thead class="text-grey-600">
        <tr>
          <th scope="col" class="pr-8 pb-2 text-left font-normal">
            {pgettext("hours report", "Task")}
          </th>
          <th scope="col" class="pb-2 text-right font-normal whitespace-nowrap">
            {pgettext("hours report", "Working time")}
          </th>
        </tr>
      </thead>
      <tbody>
        <tr :for={task <- @tasks} class="break-inside-avoid border-t border-grey-200 align-top">
          <td class="py-2 pr-8 wrap-anywhere print:py-1.5">{task.title}</td>
          <td class="py-2 text-right whitespace-nowrap tabular-nums print:py-1.5">
            {hours_and_minutes(task.minutes)}
          </td>
        </tr>
        <tr class="break-before-avoid break-inside-avoid border-t border-black align-top font-medium">
          <th scope="row" class="py-3 pr-8 text-left font-medium">
            {pgettext("project members table", "Total")}
          </th>
          <td class="py-3 text-right whitespace-nowrap tabular-nums">
            {hours_and_minutes(@total_minutes)}
            <span class="max-sm:block">
              {pgettext("hours report", "(%{hours} hours)", hours: decimal_hours(@total_minutes))}
            </span>
          </td>
        </tr>
        <tr class="break-before-avoid break-inside-avoid">
          <td colspan="2" class="text-xs text-grey-600">
            {gettext("The time of the tasks is rounded to full minutes.")}
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  attr :label, :string, required: true
  attr :name, :string, required: true
  slot :inner_block

  defp party(assigns) do
    ~H"""
    <div class="min-w-0">
      <dt class="text-grey-600">{@label}</dt>
      <dd class="mt-1 wrap-break-word">
        <p class="font-medium">{@name}</p>
        {render_slot(@inner_block)}
      </dd>
    </div>
    """
  end

  # Only a Polish company's number is a NIP.
  defp nip(%{tax_id: tax_id} = counterparty) when tax_id not in [nil, ""] do
    if CountryCodes.tax_id_type(counterparty.country, counterparty.pesel, counterparty.type) ==
         :nip,
       do: tax_id
  end

  defp nip(_counterparty), do: nil

  defp hours_and_minutes(0), do: pgettext("duration", "%{hours} h", hours: 0)
  defp hours_and_minutes(minutes), do: TimeFormatter.format_duration(minutes * 60)

  defp decimal_hours(minutes) do
    minutes |> Decimal.new() |> Decimal.div(60) |> Number.to_string!(format: "0.00")
  end

  # A name inside a CSS string: everything but plain letters, digits and spaces is a CSS escape, so
  # it can end neither the string nor the style element.
  defp css_string(text),
    do: Regex.replace(~r/[^a-zA-Z0-9 ]/u, text, fn <<char::utf8>> -> "\\#{Integer.to_string(char, 16)} " end)
end
