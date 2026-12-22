defmodule Firmowid.Core.Senders.SignInCodeSender do
  @moduledoc """
  Sends a sign-in code via `Firmowid.Core.Emails`.

  Used by the User `:otp` strategy, which passes the account, or only the address when
  there is no account yet. The account's locale, when there is one, chooses the
  email's language. A request of the sign-up flow says so in its context, and the email's button
  then leads to the flow's screen of the code instead of the login's.
  """
  use AshAuthentication.Sender

  alias Firmowid.Core.Emails
  alias Firmowid.Core.User

  @impl true
  def send(user_or_email, code, opts) do
    {email, locale} = recipient(user_or_email)

    Emails.deliver_sign_in_code(email, code, locale,
      new_account?: is_binary(user_or_email),
      code_screen: code_screen(opts)
    )
  end

  defp code_screen(opts) do
    case opts[:source_context] do
      %{code_screen: screen} -> screen
      _login -> :log_in
    end
  end

  defp recipient(%User{email: email, locale: locale}), do: {to_string(email), locale}
  defp recipient(email) when is_binary(email), do: {email, nil}
end
