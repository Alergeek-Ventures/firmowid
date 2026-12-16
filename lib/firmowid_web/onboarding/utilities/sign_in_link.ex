defmodule FirmowidWeb.Onboarding.Utilities.SignInLink do
  @moduledoc """
  The link of the sign-up flow's sign-in email. It carries what `FirmowidWeb.Auth.Utilities.SignInCodeLink`
  does, the address and the code, and also the id of the visitor's onboarding draft, all signed.

  The id is not the draft's cookie token, which never leaves the visitor's browser: it only
  names the draft to the server. A link reaches only the mailbox the code was sent to, so whoever
  opens it proved they own that mailbox, in whatever browser or on whatever device.
  """
  alias FirmowidWeb.Core.Endpoint

  @salt "onboarding sign-in link"
  # The lifetime of the code (the User `:otp` strategy's `otp_lifetime`).
  @max_age 15 * 60
  # A link past its code still opens the page that offers a new one, for a day; an older one is nobody's.
  @open_max_age 24 * 60 * 60

  @doc """
  The address of the page that signs in to `email` with `code` and founds the company of draft
  `draft_id`. A visitor who logged in in the middle of the steps (`from`, the step they were on)
  only has the draft tied to their account, and returns to that step.
  """
  @spec url(String.t(), String.t(), String.t(), String.t() | nil) :: String.t()
  def url(email, code, draft_id, from \\ nil) do
    token =
      Phoenix.Token.sign(Endpoint, @salt, %{
        "email" => email,
        "code" => code,
        "draft_id" => draft_id,
        "from" => from
      })

    Endpoint.url() <> "/rejestracja/wejdz/#{token}"
  end

  @doc "The address of the page that signs in to `email` with `code` and joins the team of the invitation `join_code`."
  @spec team_url(String.t(), String.t(), String.t()) :: String.t()
  def team_url(email, code, join_code) do
    token =
      Phoenix.Token.sign(Endpoint, @salt, %{
        "email" => email,
        "code" => code,
        "join_code" => join_code
      })

    Endpoint.url() <> "/rejestracja/zespol/wejdz/#{token}"
  end

  @doc "Whether the address a link was sent to is the one the draft has now."
  @spec same_address?(term(), term()) :: boolean()
  def same_address?(link_address, draft_address) when is_binary(link_address) and not is_nil(draft_address),
    do: String.downcase(link_address) == draft_address |> to_string() |> String.downcase()

  def same_address?(_link_address, _draft_address), do: false

  @doc """
  The binding a code typed on the screen is posted with, signed for the invitation `join_code` and
  `email`. It carries no code, so it does not stop working with it; the code's own lifetime does.
  """
  @spec team_token(String.t(), String.t()) :: String.t()
  def team_token(email, join_code), do: Phoenix.Token.sign(Endpoint, @salt, %{"email" => email, "join_code" => join_code})

  @doc """
  The payload of a binding a login is made with: a link's token while its code lives, and a token
  without a code (`token/3`, `team_token/2`) as long as it opens pages. The code itself is checked by
  the sign-in, so a binding that outlived one code still serves the next one.
  """
  @spec binding(String.t()) :: {:ok, map()} | :invalid
  def binding(token) do
    case verify(token) do
      {:ok, payload} -> {:ok, payload}
      {:expired, %{"code" => _code}} -> :invalid
      {:expired, payload} -> {:ok, payload}
      :invalid -> :invalid
    end
  end

  @doc "A signed address of the draft alone, for a link that already stopped working."
  @spec token(String.t(), String.t(), String.t() | nil) :: String.t()
  def token(email, draft_id, from \\ nil),
    do: Phoenix.Token.sign(Endpoint, @salt, %{"email" => email, "draft_id" => draft_id, "from" => from})

  @doc """
  The payload of a link's token: `{:ok, payload}` while the code is valid, `{:expired, payload}`
  for a genuine link that is older than the code, `:invalid` for anything else.
  """
  @spec verify(String.t()) :: {:ok, map()} | {:expired, map()} | :invalid
  def verify(token) do
    case Phoenix.Token.verify(Endpoint, @salt, token, max_age: @open_max_age) do
      {:ok, payload} ->
        case Phoenix.Token.verify(Endpoint, @salt, token, max_age: @max_age) do
          {:ok, _payload} -> {:ok, payload}
          {:error, :expired} -> {:expired, payload}
        end

      {:error, _reason} ->
        :invalid
    end
  end
end
