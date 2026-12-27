defmodule FirmowidWeb.Onboarding.Utilities.CodeRequest do
  @moduledoc """
  Asks for a sign-in code from a sign-up screen: the code strategy's own request, with its limits and
  its e-mail.
  """
  use Gettext, backend: Firmowid.Gettext

  alias AshAuthentication.Info
  alias AshAuthentication.Strategy
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Plugs.PendingIdentity
  alias FirmowidWeb.Auth.Plugs.PendingPassword

  @email_format ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  @doc "Whether `email` is written as an address."
  @spec address?(String.t()) :: boolean()
  def address?(email), do: Regex.match?(@email_format, email)

  @typedoc "The screen of the code the e-mail's button leads to: the sign-up's or the login's."
  @type code_screen :: :sign_up | :log_in

  @doc "Sends a code to `email`. Any error but the limit of the requests raises."
  @spec send_code(String.t(), code_screen()) :: :ok | {:error, :limit}
  def send_code(email, code_screen) do
    strategy = Info.strategy!(User, :otp)

    case Strategy.action(strategy, :request, %{"email" => email}, context: %{code_screen: code_screen}) do
      :ok -> :ok
      {:error, reason} -> if rate_limited?(reason), do: {:error, :limit}, else: raise(reason)
    end
  end

  @doc "Sends the code of a new account with a password, and keeps the password for when the code comes back."
  @spec send_for_password(Plug.Conn.t(), String.t(), String.t(), code_screen()) ::
          {:ok, Plug.Conn.t()} | {:error, :limit}
  def send_for_password(conn, email, password, code_screen) do
    with :ok <- send_code(email, code_screen),
         do: {:ok, conn |> PendingIdentity.forget() |> PendingPassword.put(email, password)}
  end

  @doc "What is said when the limit of the requests is reached (see the User `rate_limit` section)."
  @spec too_many_codes() :: String.t()
  def too_many_codes, do: pgettext("registration", "Too many codes for this address. Try again in a few minutes.")

  defp rate_limited?(%{errors: errors}) when is_list(errors), do: Enum.any?(errors, &rate_limited?/1)

  defp rate_limited?(%{caused_by: caused_by}), do: rate_limited?(caused_by)
  defp rate_limited?(%AshRateLimiter.LimitExceeded{}), do: true
  defp rate_limited?(_reason), do: false
end
