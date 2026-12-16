defmodule Firmowid.Mailer do
  @moduledoc """
  Sends the application's email through Resend (`Swoosh.Adapters.Resend` in production).
  """
  use Swoosh.Mailer, otp_app: :firmowid

  import Swoosh.Email

  alias Firmowid.Mailer.Letter

  @doc """
  Sends the email as Firmowid's notifications. A reply goes to support, where it becomes a
  ticket; an email whose reply belongs to someone else sets its own `reply_to` after this.

  Resend verified the whole firmowid.pl domain, so the address needs no DNS change.
  """
  @spec from_notifications(Swoosh.Email.t()) :: Swoosh.Email.t()
  def from_notifications(email) do
    email
    |> from({"Firmowid", "powiadomienia@firmowid.pl"})
    |> reply_to("pomoc@firmowid.pl")
  end

  @doc """
  Sends an email to the users in their own languages (Polish for those who chose none):
  `build` gets a language and the addresses of the users who have it, and returns that
  language's email. Users with the same language share one email, so a company whose
  admins all use one language gets a single email, as before.

  `build` runs with that language as the Gettext and Cldr locale, so dates and amounts
  formatted without an explicit locale follow it too. When one of the emails fails, the
  ones before it are already sent.
  """
  @spec deliver_in_languages([%{email: term(), locale: atom() | nil}], (String.t(), [String.t()] ->
                                                                          Swoosh.Email.t())) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_in_languages(users, build) do
    users
    |> Enum.group_by(&Letter.recipient_lang(&1.locale), &to_string(&1.email))
    |> Enum.reduce_while({:ok, []}, fn {lang, addresses}, {:ok, sent} ->
      email =
        Gettext.with_locale(Firmowid.Gettext, lang, fn ->
          Firmowid.Cldr.with_locale(lang, fn -> build.(lang, addresses) end)
        end)

      case deliver(email) do
        {:ok, _metadata} -> {:cont, {:ok, sent ++ [email]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
