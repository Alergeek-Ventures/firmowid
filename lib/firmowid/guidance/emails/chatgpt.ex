defmodule Firmowid.Guidance.Emails.Chatgpt do
  @moduledoc """
  The email about the Firmowid plugin in ChatGPT (`Firmowid.Core.ChatgptPluginEmail`) to the
  members who see the company's invoices (admins, accounting and invoicing), from the tenth
  day after the organization was created, and not before `@starts_on`.

  It waits for KSeF, so ChatGPT has invoices to answer about; until then the next email due
  goes instead. A member who already connected ChatGPT to this organization (an OAuth
  consent of a chatgpt.com client) does not get it; when nobody is left, it is skipped.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Core.ChatgptPluginEmail
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Guidance
  alias Firmowid.Ksef
  alias FirmowidWeb.Auth.Components.ClientLogo

  require Ash.Query

  # The first day the email goes out: after the holidays.
  @starts_on ~D[2027-01-07]

  @impl true
  def key, do: :chatgpt

  @impl true
  def due?(organization, today) do
    Date.compare(today, @starts_on) != :lt and
      Guidance.days_since_signup(organization, today) >= 10
  end

  # Employees and sales invoicing see no invoices of the company in ChatGPT.
  @impl true
  def audience, do: :invoicing

  @impl true
  def content(%{members: members, scope: scope}) do
    if Ksef.connected?(scope) do
      connected = chatgpt_users(scope)

      case Enum.reject(members, &MapSet.member?(connected, &1.id)) do
        [] -> :skip
        members -> {:ok, %{variant: :plugin, members: members}}
      end
    else
      :later
    end
  end

  @impl true
  def build(recipient, _content), do: ChatgptPluginEmail.build(recipient)

  defp chatgpt_users(scope) do
    client_ids =
      OauthClient
      |> Ash.Query.filter(not is_nil(cimd_url))
      |> Ash.Query.select([:id, :cimd_url])
      |> Ash.read!(scope: scope)
      |> Enum.filter(&(ClientLogo.app(&1.cimd_url) == :chatgpt))
      |> Enum.map(& &1.id)

    OauthConsent
    |> Ash.Query.filter(client_id in ^client_ids)
    |> Ash.Query.select([:user_id])
    |> Ash.read!(scope: scope)
    |> MapSet.new(& &1.user_id)
  end
end
