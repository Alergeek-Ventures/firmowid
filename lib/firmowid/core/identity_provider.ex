defmodule Firmowid.Core.IdentityProvider do
  @moduledoc """
  The external accounts a person can sign in with, and what each proves about an e-mail address.

  Google is always offered. The others are offered once their credentials are configured (see
  `config/runtime.exs`), so an environment without them shows no button that cannot work.
  """
  @type t :: :google | :facebook | :microsoft | :apple

  @names %{google: "Google", facebook: "Facebook", microsoft: "Microsoft", apple: "Apple"}
  @all [:google, :facebook, :microsoft, :apple]

  # The tenant of every personal Microsoft account (outlook.com, hotmail.com, live.com).
  @microsoft_personal_tenant "9188040d-6c67-4c5b-b112-36a304b66dad"

  @doc "Every provider the code supports, in the order they are shown."
  @spec all() :: [t()]
  def all, do: @all

  @doc "The providers offered in this environment."
  @spec enabled() :: [t()]
  def enabled, do: Enum.filter(@all, &enabled?/1)

  defp enabled?(:google), do: true

  defp enabled?(provider) do
    credentials = credentials(provider)
    credentials != [] and Enum.all?(credentials, fn {_key, value} -> value not in [nil, ""] end)
  end

  @doc "The provider's configured credentials."
  @spec credentials(t()) :: keyword()
  def credentials(provider), do: :firmowid |> Application.get_env(:identity_providers, []) |> Keyword.get(provider, [])

  @doc "The provider's name as people know it."
  @spec name(t()) :: String.t()
  def name(provider), do: Map.fetch!(@names, provider)

  @doc """
  Whether the provider vouches that the person owns the address in `user_info`.

  An address it does not vouch for must never lead to the account that has it. Facebook says
  nothing about the address. The administrator of any Microsoft directory can write any address
  into its `email` claim, so only `xms_edov` (the directory owns the address's domain) and personal
  accounts count, never an `email_verified` claim, which Microsoft does not send.
  See https://learn.microsoft.com/entra/identity-platform/optional-claims-reference.
  """
  @spec proven_email?(t(), map()) :: boolean()
  def proven_email?(:apple, %{"email_verified" => verified}), do: verified in [true, "true"]

  def proven_email?(:microsoft, user_info) do
    user_info["xms_edov"] in [true, "true", 1, "1"] or
      user_info["tid"] == @microsoft_personal_tenant
  end

  def proven_email?(_provider, _user_info), do: false

  @doc "The path of the User strategy's callback, as registered with the provider."
  @spec callback_path(t()) :: String.t()
  def callback_path(provider) when provider in @all, do: "/auth/user/#{provider}/callback"
end
