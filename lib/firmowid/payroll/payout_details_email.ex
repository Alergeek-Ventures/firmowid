defmodule Firmowid.Payroll.PayoutDetailsEmail do
  @moduledoc "Reminds an employee to enter the bank account number their pay goes to."

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.User
  alias Firmowid.Mailer

  @doc "Sends the reminder to the employee, in their language."
  @spec deliver(User.t()) :: {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver(user) do
    Mailer.deliver_to_each([user], fn lang, address ->
      assigns = %{
        lang: lang,
        url: url(~p"/ustawienia/profil"),
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(address)
      |> Mailer.from_notifications()
      |> subject(title())
      |> html_body(render_html(assigns))
      |> text_body(render_text(assigns))
    end)
  end

  defp title, do: gettext("Enter the account number for your pay")

  defp lead,
    do:
      gettext(
        "Your employer does not have the bank account number to pay you to. Enter it in your profile, under Finances."
      )

  defp render_html(assigns) do
    to_html(~H"""
    <.letter title={title()} preheader={lead()} lang={@lang}>
      <.paragraph margin_bottom={16}>{typeset(lead())}</.paragraph>
      <.action href={@url}>{gettext("Open your profile in Firmowid")}</.action>
      <:footer>
        <.fallback_line href={@url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext("You receive this email because your employer sent you a reminder from Firmowid.")}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp render_text(assigns) do
    """
    #{title()}

    #{lead()}

    #{gettext("Open your profile in Firmowid")}:
    #{assigns.url}
    """
  end
end
