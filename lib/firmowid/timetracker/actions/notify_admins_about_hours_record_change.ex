defmodule Firmowid.Timetracker.Actions.NotifyAdminsAboutHoursRecordChange do
  @moduledoc "Delivers submitted hours record change requests to organization administrators, each in their own language (Polish when they chose none)."
  use Ash.Resource.Actions.Implementation
  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core
  alias Firmowid.Mailer
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker.HoursRecord
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Management.Utilities.Navigation

  @impl true
  def run(%{arguments: %{signal: signal}}, _opts, _context) do
    organization_id = signal.organization_id

    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :hours_record_change_notifier},
      tenant: organization_id
    }

    with {:ok, record} <- HoursRecord.get(signal.hours_record_id, scope: scope),
         {:ok, admins} <- Core.list_users(%{status: :active, role: :admin}, scope: scope),
         {:ok, _emails} <- deliver(record, admins) do
      :ok
    end
  end

  defp deliver(_record, []), do: {:error, :no_organization_admins}

  defp deliver(record, admins) do
    employee_email = record.member.user && to_string(record.member.user.email)

    employee =
      case record.member.name do
        name when is_binary(name) and name != "" -> name
        _ -> employee_email || ""
      end

    month = Date.new!(record.year, record.month, 1)
    url = employee_url(record.member_id, month)

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> reply_to_employee(employee_email)
      |> subject(gettext("Hours record change request"))
      |> html_body(render_html(record, employee, employee_email, month, url, lang))
      |> text_body(render_text(record, employee, employee_email, month, url))
    end)
  end

  # Employee pages are keyed by membership, which outlives a closed account.
  defp employee_url(member_id, month) do
    Endpoint.url() <> Navigation.employee_path(member_id, %{miesiac: month})
  end

  defp reply_to_employee(email, nil), do: email

  defp reply_to_employee(email, address), do: reply_to(email, address)

  defp render_html(record, employee, employee_email, month, url, lang) do
    assigns = %{
      title: headline(record.change_request_kind, employee, month),
      reason: record.change_request_reason,
      employee_email: employee_email,
      url: url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter title={@title} preheader={@reason} lang={@lang}>
      <.quotation label={gettext("Reason")} margin="0 0 24px">{@reason}</.quotation>
      <.paragraph :if={@employee_email}>
        {gettext("Replies to this email go to %{email}.", email: @employee_email)}
      </.paragraph>
      <.action href={@url}>{gettext("Review the request")}</.action>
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

  defp render_text(record, employee, employee_email, month, url) do
    replies =
      if employee_email do
        "\n\n" <> gettext("Replies to this email go to %{email}.", email: employee_email)
      else
        ""
      end

    """
    #{headline(record.change_request_kind, employee, month)}
    #{gettext("Employee")}: #{employee}
    #{gettext("Period")}: #{period(month)}
    #{gettext("Reason")}: #{record.change_request_reason}#{replies}

    #{gettext("Review the request")}: #{url}
    """
  end

  defp period(month) do
    Firmowid.Cldr.Date.to_string!(month, format: "LLLL y")
  end

  defp headline(kind, employee, month) do
    period = period(month)

    case kind do
      :correction ->
        gettext("%{employee} asks to correct the hours record for %{period}",
          employee: employee,
          period: period
        )

      :cancellation ->
        gettext("%{employee} asks to cancel the hours record for %{period}",
          employee: employee,
          period: period
        )
    end
  end
end
