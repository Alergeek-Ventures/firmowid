defmodule Firmowid.Core.Senders.SignInCodeSender do
  @moduledoc """
  Sends a sign-in code via `Firmowid.Core.Emails`, with a link that fills it in.

  Used by the User `:otp` strategy, which passes the account, or only the address when
  there is no account yet. The account's locale, when there is one, chooses the
  email's language.
  """
  use AshAuthentication.Sender

  alias Firmowid.Core.Emails
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Utilities.SignInCodeLink
  alias FirmowidWeb.Onboarding.Utilities.SignInLink

  @impl true
  def send(user_or_email, code, opts) do
    {email, locale} = recipient(user_or_email)
    Emails.deliver_sign_in_code(email, code, link(opts[:source_context], email, code), locale)
  end

  # The sign-up flow names its draft when it asks for the code; the link then founds that
  # draft's company. Every other request gets the plain sign-in link.
  defp link(%{onboarding_draft_id: draft_id} = context, email, code) when is_binary(draft_id),
    do: SignInLink.url(email, code, draft_id, context[:onboarding_from])

  defp link(%{onboarding_join_code: join_code}, email, code) when is_binary(join_code),
    do: SignInLink.team_url(email, code, join_code)

  defp link(_source_context, email, code), do: SignInCodeLink.url(email, code)

  defp recipient(%User{email: email, locale: locale}), do: {to_string(email), locale}
  defp recipient(email) when is_binary(email), do: {email, nil}
end
