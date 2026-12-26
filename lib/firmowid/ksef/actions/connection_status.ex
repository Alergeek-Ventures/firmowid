defmodule Firmowid.Ksef.Actions.ConnectionStatus do
  @moduledoc "Projects KSeF connection metadata for authorized invoice readers without loading secrets."

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core.ServiceAccount
  alias Firmowid.Core.User
  alias Firmowid.Ksef.Credential
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl true
  def run(_input, _opts, %{actor: %User{member: %{organization_id: tenant, role: role}}, tenant: tenant})
      when is_binary(tenant) do
    with {:ok, credential} <- credential_metadata(tenant) do
      {:ok, project(credential, role == :admin)}
    end
  end

  # System actors bound to the organization that issue its invoices or email its owner,
  # which never connect it.
  def run(_input, _opts, %{actor: %SystemActor{org_id: tenant, role: role}, tenant: tenant})
      when is_binary(tenant) and role in [:sales_invoice_processor, :guidance_mailer] do
    with {:ok, credential} <- credential_metadata(tenant) do
      {:ok, project(credential, false)}
    end
  end

  # A company API key's account, which issues invoices but never connects KSeF.
  def run(_input, _opts, %{actor: %ServiceAccount{organization_id: tenant}, tenant: tenant}) when is_binary(tenant) do
    with {:ok, credential} <- credential_metadata(tenant) do
      {:ok, project(credential, false)}
    end
  end

  # This must also reject mismatched tenants for admins, whose policy bypass is global.
  def run(_input, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  # Authorization precedes this tenant-bound privileged projection; selecting metadata
  # keeps encrypted credentials out of the read and never grants readers credential access.
  defp credential_metadata(tenant) do
    scope = %Scope{actor: %SystemActor{org_id: tenant, role: :ksef_session}, tenant: tenant}
    Credential.get_internal(scope: scope, query: [select: [:status, :auth_type, :expires_on]])
  end

  defp project(nil, can_connect) do
    %{status: :disconnected, can_connect: can_connect, data_freshness: :unknown}
  end

  defp project(credential, can_connect) do
    %{
      status: connection_status(credential),
      can_connect: can_connect,
      auth_method: credential.auth_type,
      expires_on: credential.expires_on,
      data_freshness: :unknown
    }
  end

  @doc "Projects a credential's stored status and expiration date, never secrets, into a connection status."
  @spec connection_status(Credential.t(), Date.t()) :: :connected | :connecting | :expired
  def connection_status(credential, today \\ Date.utc_today())

  def connection_status(%{status: status, expires_on: expires_on}, today) when status in [:working, :refreshing] do
    if expires_on && Date.before?(expires_on, today), do: :expired, else: :connected
  end

  def connection_status(%{status: status}, _today)
      when status in [:authenticating, :authenticating_epuap, :preparing_enrollment, :wait_for_certificate],
      do: :connecting
end
