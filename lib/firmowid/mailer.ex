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
  Sends each user their own email, in their language (Polish for those who chose none):
  `build` gets the language and the user's address and returns the email.

  `build` runs with that language as the Gettext and Cldr locale, so dates and amounts
  formatted without an explicit locale follow it too. When one of the emails fails, the
  ones before it are already sent.
  """
  @spec deliver_to_each([%{email: term(), locale: atom() | nil}], (String.t(), String.t() ->
                                                                     Swoosh.Email.t())) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_to_each(users, build) do
    Enum.reduce_while(users, {:ok, []}, fn user, {:ok, sent} ->
      lang = Letter.recipient_lang(user.locale)

      email =
        Gettext.with_locale(Firmowid.Gettext, lang, fn ->
          Firmowid.Cldr.with_locale(lang, fn -> build.(lang, to_string(user.email)) end)
        end)

      case deliver(email) do
        {:ok, _metadata} -> {:cont, {:ok, sent ++ [email]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
