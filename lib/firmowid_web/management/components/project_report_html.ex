defmodule FirmowidWeb.Management.Components.ProjectReportHtml do
  @moduledoc "The page of a project's monthly hours for the client, printed from the browser."
  use FirmowidWeb, :html

  import FirmowidUI.Invoicing.Components.Print, only: [a4_page: 1]

  alias Firmowid.TimeFormatter

  def show(assigns) do
    ~H"""
    <main id="project-report">
      <.a4_page class="max-sm:w-auto">
        <header class="flex items-start justify-between gap-8">
          <div class="min-w-0">
            <p class="text-sm text-grey-700">{@current_org.display_name}</p>
            <h1 class="mt-1 text-2xl font-medium">{gettext("Hours worked")}</h1>
          </div>
          <p class="shrink-0 text-sm">{TimeFormatter.format_date(@month, "LLLL y")}</p>
        </header>

        <dl class="mt-8 grid grid-cols-2 gap-8 text-sm">
          <div class="min-w-0">
            <dt class="text-grey-700">{gettext("Project")}</dt>
            <dd class="mt-1 font-medium wrap-break-word">{@project.name}</dd>
          </div>
          <div :if={@project.counterparty} class="min-w-0">
            <dt class="text-grey-700">{pgettext("project", "Client")}</dt>
            <dd class="mt-1 font-medium wrap-break-word">{@project.counterparty.display_label}</dd>
          </div>
        </dl>

        <table class="mt-8 w-full text-sm">
          <tbody>
            <tr :for={task <- @tasks} class="break-inside-avoid border-t border-grey-200 align-top">
              <td class="py-2 pr-8 wrap-anywhere">{task.title}</td>
              <td class="py-2 text-right whitespace-nowrap tabular-nums">
                {TimeFormatter.format_duration(task.duration)}
              </td>
            </tr>
            <tr class="break-inside-avoid border-t border-black font-medium">
              <th scope="row" class="py-3 pr-8 text-left font-medium">
                {pgettext("project members table", "Total")}
              </th>
              <td class="py-3 text-right whitespace-nowrap tabular-nums">
                {TimeFormatter.format_duration(@total)}
              </td>
            </tr>
          </tbody>
        </table>
      </.a4_page>
    </main>
    """
  end
end
