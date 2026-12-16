defmodule Firmowid.Timetracker.LeaveRequestEmails do
  @moduledoc """
  Emails for leave/absence requests. Dispatches notifications to org admins when a new
  request is submitted, each admin in their own language (Polish when they chose none).
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Member
  alias Firmowid.Core.User
  alias Firmowid.Mailer
  alias Firmowid.Timetracker.LeaveRequest

  @doc """
  Notifies the admins that a new leave/absence request was submitted.
  """
  @spec deliver_new_leave_request(
          [User.t() | map()],
          LeaveRequest.t(),
          Swoosh.Attachment.t() | nil,
          Member.t() | map()
        ) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_new_leave_request(admins, leave_request, attachment, employee) do
    employee_name = employee_name(employee)
    url = leave_tab_url(employee.id)

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(subject_line(leave_request.category, employee_name))
      |> html_body(render_html(employee_name, leave_request, url, lang))
      |> text_body(render_text(employee_name, leave_request, url))
      |> then(fn email ->
        if attachment, do: Swoosh.Email.attachment(email, attachment), else: email
      end)
    end)
  end

  # sobelow_skip ["XSS.Raw"]
  # format_note/1 HTML-escapes the user's note before adding fixed <br> tags;
  # raw/1 preserves those line breaks without trusting any user-supplied markup.
  defp render_html(employee_name, leave_request, url, lang) do
    assigns = %{
      title: title(leave_request.category),
      employee_name: employee_name,
      reason_label: reason_label(leave_request.reason),
      period: period(leave_request),
      note: format_note(leave_request.note),
      url: url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter title={@title} preheader={"#{@employee_name}, #{@period}"} lang={@lang}>
      <.detail_row label={gettext("Employee")} value={@employee_name} />
      <.detail_row label={pgettext("leave request", "Type")} value={@reason_label} />
      <.detail_row label={gettext("Period")} value={@period} />
      <.quotation :if={@note != ""} label={gettext("Additional information")}>
        {Phoenix.HTML.raw(@note)}
      </.quotation>
      <.action href={@url}>{gettext("Open the request in Firmowid")}</.action>
      <:footer>
        <.fallback_line href={@url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext("You receive this email as an organization administrator in Firmowid.")}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp render_text(employee_name, leave_request, url) do
    note =
      case leave_request.note do
        note when note in [nil, ""] -> ""
        note -> "#{gettext("Additional information")}: #{note}\n\n"
      end

    """
    #{title(leave_request.category)}
    #{gettext("Employee")}: #{employee_name}
    #{pgettext("leave request", "Type")}: #{reason_label(leave_request.reason)}
    #{gettext("Period")}: #{period(leave_request)}

    #{note}#{gettext("Open the request in Firmowid")}:
    #{url}
    """
  end

  defp employee_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp employee_name(%{user: %{email: email}}), do: to_string(email)
  defp employee_name(%{user: nil}), do: ""

  defp leave_tab_url(member_id), do: url(~p"/zarzadzanie/pracownicy/#{member_id}/urlopy")

  defp subject_line(:leave, employee), do: gettext("New leave request: %{employee}", employee: employee)

  defp subject_line(:absence, employee), do: gettext("New absence request: %{employee}", employee: employee)

  defp title(:leave), do: gettext("New leave request")
  defp title(:absence), do: gettext("New absence request")

  # The labels of the leave pages (FirmowidWeb.Timetracker.Utilities.LeavePresentation).
  defp reason_label(:vacation), do: pgettext("leave type", "Annual leave")
  defp reason_label(:sick), do: pgettext("leave type", "Sick leave")
  defp reason_label(:unpaid), do: pgettext("leave type", "Unpaid leave")
  defp reason_label(:indisposition), do: pgettext("leave type", "Indisposition")
  defp reason_label(:rest), do: pgettext("leave type", "Rest")
  defp reason_label(:other), do: pgettext("leave type", "Other")

  defp period(leave_request), do: "#{format_date(leave_request.starts_on)} – #{format_date(leave_request.ends_on)}"

  defp format_note(note) when note in [nil, ""], do: ""

  defp format_note(note) do
    note
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
    |> String.replace("\n", "<br>")
  end

  defp format_date(date), do: Calendar.strftime(date, "%d.%m.%Y")
end
