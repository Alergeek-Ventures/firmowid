defmodule Firmowid.Core.Senders.SignInCodeSender do
  @moduledoc """
  Sends a sign-in code via `Firmowid.Core.Emails`, with a link that fills it in.

  Used by the User `:otp` strategy, which passes the account, or only the address when
  there is no account yet.
  """
  use AshAuthentication.Sender

  alias Firmowid.Core.Emails
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Utilities.SignInCodeLink

  @impl true
  def send(user_or_email, code, _opts) do
    email = address(user_or_email)
    Emails.deliver_sign_in_code(email, code, SignInCodeLink.url(email, code))
  end

  defp address(%User{email: email}), do: to_string(email)
  defp address(email) when is_binary(email), do: email
end
