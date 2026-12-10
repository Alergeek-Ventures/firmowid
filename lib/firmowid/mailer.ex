defmodule Firmowid.Mailer do
  @moduledoc """
  Sends the application's email through Resend (`Swoosh.Adapters.Resend` in production).
  """
  use Swoosh.Mailer, otp_app: :firmowid

  import Swoosh.Email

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
end
