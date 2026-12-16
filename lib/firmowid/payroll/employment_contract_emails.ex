defmodule Firmowid.Payroll.EmploymentContractEmails do
  @moduledoc """
  Emails for employment contract lifecycle events.

  Notifies employees about contracts awaiting signature and admins when a signed
  contract is submitted.
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Member
  alias Firmowid.Core.User
  alias Firmowid.Mailer
  alias Firmowid.Payroll.UserEmploymentContract

  @doc """
  Notifies the employee that a new pending_signature contract awaits signing.
  """
  @spec deliver_pending_signature(Member.t() | map(), UserEmploymentContract.t()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_pending_signature(member, contract) do
    url = profile_url()

    Mailer.deliver_in_languages([member.user], fn lang, addresses ->
      assigns = %{
        signed_at: format_date(contract.signed_at),
        starts_at: format_date(contract.starts_at),
        contract_type: contract_type_label(contract.contract_type),
        position: contract.position || "—",
        url: url,
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(gettext("Your employment contract is waiting for your signature"))
      |> html_body(render_pending_signature_html(assigns))
      |> text_body(render_pending_signature_text(assigns))
    end)
  end

  @doc """
  Notifies organization admins that an employee submitted a signed contract.
  """
  @spec deliver_signed_submitted_to_admins(
          [User.t() | map()],
          UserEmploymentContract.t(),
          Member.t() | map()
        ) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_signed_submitted_to_admins(admins, contract, employee) do
    employee_name = user_name(employee)
    url = employee_profile_url(employee)

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      assigns = %{
        employee_name: employee_name,
        signed_at: format_date(contract.signed_at),
        starts_at: format_date(contract.starts_at),
        contract_type: contract_type_label(contract.contract_type),
        position: contract.position || "—",
        url: url,
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(gettext("Signed contract: %{employee}", employee: employee_name))
      |> html_body(render_admin_signed_html(assigns))
      |> text_body(render_admin_signed_text(assigns))
    end)
  end

  defp render_pending_signature_html(assigns) do
    to_html(~H"""
    <.letter
      title={gettext("Your employment contract is waiting for your signature")}
      preheader={
        gettext("%{contract_type}, from %{starts_at}",
          contract_type: @contract_type,
          starts_at: @starts_at
        )
      }
      lang={@lang}
    >
      <.paragraph margin_bottom={16}>
        {gettext(
          "Download the contract from your profile, sign it and upload the signed version there."
        )}
      </.paragraph>
      <.detail_row label={gettext("Contract date")} value={@signed_at} />
      <.detail_row label={gettext("Start date")} value={@starts_at} />
      <.detail_row label={gettext("Contract type")} value={@contract_type} />
      <.detail_row label={gettext("Position")} value={@position} />
      <.action href={@url}>{gettext("Open your profile in Firmowid")}</.action>
      <:footer>
        <.fallback_line href={@url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext(
            "You receive this email because a contract in Firmowid is waiting for your signature."
          )}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp render_pending_signature_text(assigns) do
    """
    #{gettext("Your employment contract is waiting for your signature")}

    #{gettext("Download the contract from your profile, sign it and upload the signed version there.")}

    #{gettext("Contract date")}: #{assigns.signed_at}
    #{gettext("Start date")}: #{assigns.starts_at}
    #{gettext("Contract type")}: #{assigns.contract_type}
    #{gettext("Position")}: #{assigns.position}

    #{gettext("Open your profile in Firmowid")}:
    #{assigns.url}
    """
  end

  defp render_admin_signed_html(assigns) do
    to_html(~H"""
    <.letter
      title={gettext("Signed contract: %{employee}", employee: @employee_name)}
      preheader={
        gettext("%{contract_type}, from %{starts_at}",
          contract_type: @contract_type,
          starts_at: @starts_at
        )
      }
      lang={@lang}
    >
      <.paragraph margin_bottom={16}>
        {gettext("The document is in the employee's profile.")}
      </.paragraph>
      <.detail_row label={gettext("Employee")} value={@employee_name} />
      <.detail_row label={gettext("Contract date")} value={@signed_at} />
      <.detail_row label={gettext("Start date")} value={@starts_at} />
      <.detail_row label={gettext("Contract type")} value={@contract_type} />
      <.detail_row label={gettext("Position")} value={@position} />
      <.action href={@url}>{gettext("Open the employee's profile in Firmowid")}</.action>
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

  defp render_admin_signed_text(assigns) do
    """
    #{gettext("Signed contract: %{employee}", employee: assigns.employee_name)}

    #{gettext("The document is in the employee's profile.")}

    #{gettext("Employee")}: #{assigns.employee_name}
    #{gettext("Contract date")}: #{assigns.signed_at}
    #{gettext("Start date")}: #{assigns.starts_at}
    #{gettext("Contract type")}: #{assigns.contract_type}
    #{gettext("Position")}: #{assigns.position}

    #{gettext("Open the employee's profile in Firmowid")}:
    #{assigns.url}
    """
  end

  defp user_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp user_name(%{user: %{email: email}}), do: to_string(email)
  defp user_name(%{user: nil}), do: ""

  defp profile_url do
    url(~p"/ustawienia/profil")
  end

  defp employee_profile_url(%{id: member_id}), do: url(~p"/zarzadzanie/pracownicy/#{member_id}/profil")

  defp contract_type_label(:uop), do: gettext("Employment contract")
  defp contract_type_label(:b2b), do: "B2B"
  defp contract_type_label(:uz), do: gettext("Contract of mandate")
  defp contract_type_label(:uod), do: gettext("Contract for specific work")
  defp contract_type_label(nil), do: "—"

  defp format_date(nil), do: "—"
  defp format_date(%Date{} = date), do: Calendar.strftime(date, "%d.%m.%Y")
end
