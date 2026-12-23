defmodule FirmowidWeb.Admin.Utilities.OrganizationOverview do
  @moduledoc """
  Facts about one organization for the superuser organizations list and its detail
  page: who owns it, who signed in last, how far it got with Firmowid (bank, invoices,
  KSeF imports, the AI assistant) and where its billing comes from. Counts and dates only,
  never the content of the organization's documents.
  """

  alias Firmowid.Core
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.Organization
  alias Firmowid.Finances
  alias Firmowid.Invoicing

  @typedoc """
  What we want every customer to have: a synchronizing bank, KSeF, and a sign-in or a sales
  invoice in the last 30 days.
  """
  @type step :: :bank | :ksef | :activity

  @typedoc """
  `:missing` was never connected. `:expired` and `:disconnected` are connections the customer
  made that no longer work: the consent or certificate ran out, or the connection broke.
  """
  @type step_status :: :done | :missing | :expired | :disconnected

  @typedoc "Where the organization's plan comes from."
  @type billing_source :: :stripe | :granted | :free | :blocked

  @doc "Returns the owner, the latest sign-in and the usage counts of the organization."
  @spec load!(Organization.t(), map()) :: map()
  def load!(%Organization{} = organization, %{system_role: :superuser} = actor) do
    scope = %Firmowid.Scope{actor: actor, tenant: organization.id}
    users = Core.list_users!(%{status: :active}, scope: scope, load: [:member])

    %{
      logo: logo(organization, scope),
      owner: Enum.find(users, &(&1.id == organization.owner_id)),
      active_users_count: length(users),
      last_sign_in: last_sign_in(users),
      bank: bank(scope),
      sales_invoices_count: count!(Invoicing.query_to_list_sales_invoices(%{}, scope: scope), scope),
      last_sales_invoice_at: last_sales_invoice_at(scope),
      ksef_cost_invoices_count:
        count!(
          Invoicing.query_to_list_cost_invoices(%{is_ksef_imported: true}, scope: scope),
          scope
        ),
      assistant_connections_count: count!(OauthConsent.query_to_list(%{}, scope: scope), scope)
    }
  end

  @doc """
  Returns the steps of an organization with their statuses, from its overview
  (`load!/2`) and its KSeF connection status. The steps are independent: a company that
  signs in every day but never connected a bank misses the bank step.
  """
  @spec steps(atom(), map(), DateTime.t()) :: [{step(), step_status()}]
  def steps(ksef_status, overview, now) do
    [
      bank: connection_step(overview.bank.status),
      ksef: connection_step(ksef_status),
      activity: done_or_missing(active?(overview, now))
    ]
  end

  defp active?(overview, now) do
    recent?(last_sign_in_at(overview), now) or recent?(overview.last_sales_invoice_at, now)
  end

  defp connection_step(:connected), do: :done
  defp connection_step(status) when status in [:expired, :disconnected], do: status
  defp connection_step(status) when status in [:connecting, :not_connected], do: :missing

  defp done_or_missing(true), do: :done
  defp done_or_missing(false), do: :missing

  @doc "Whether the moment falls in the 30 days before `now`; `nil` never does."
  @spec recent?(DateTime.t() | nil, DateTime.t()) :: boolean()
  def recent?(nil, _now), do: false
  def recent?(at, now), do: DateTime.diff(now, at, :day) < 30

  @doc "Returns when someone last signed in to the organization, from its overview."
  @spec last_sign_in_at(map()) :: DateTime.t() | nil
  def last_sign_in_at(%{last_sign_in: nil}), do: nil
  def last_sign_in_at(%{last_sign_in: user}), do: user.last_signed_in_at

  @doc """
  Returns where the organization's plan comes from. Needs the `plan_granted?`
  calculation loaded.
  """
  @spec billing_source(Organization.t()) :: billing_source()
  def billing_source(%{billing_plan: :no_plan}), do: :blocked
  def billing_source(%{stripe_subscription_id: id}) when is_binary(id), do: :stripe
  def billing_source(%{plan_granted?: true}), do: :granted
  def billing_source(_org), do: :free

  defp last_sign_in(users) do
    users
    |> Enum.reject(&is_nil(&1.last_signed_in_at))
    |> Enum.max_by(& &1.last_signed_in_at, DateTime, fn -> nil end)
  end

  # Whether transactions still come in, unlike the billing count of synced accounts, which
  # keeps the ones whose consent expired. Accounts typed in by hand are no connection.
  defp bank(scope) do
    accounts =
      Finances.list_bank_accounts!(
        scope: scope,
        query: [filter: [gocardless_id: [is_nil: false]]],
        load: [:syncable?, :sync_stopped?, :requisition]
      )

    {expired, valid} = Enum.split_with(accounts, &consent_expired?(&1.requisition))
    synced_count = Enum.count(valid, &(&1.syncable? and not &1.sync_stopped?))

    status =
      cond do
        synced_count > 0 -> :connected
        accounts == [] -> :not_connected
        # Among several broken banks the expired one is what the customer can renew.
        expired != [] -> :expired
        true -> :disconnected
      end

    %{status: status, synced_accounts_count: synced_count}
  end

  # The requisition turns :expired only when a sync, run every two days, finds the consent ended.
  defp consent_expired?(%{status: :expired}), do: true

  defp consent_expired?(%{access_expires_at: %DateTime{} = at}), do: DateTime.before?(at, DateTime.utc_now())

  defp consent_expired?(_requisition), do: false

  defp last_sales_invoice_at(scope) do
    query = [sort: [inserted_at: :desc], limit: 1, select: [:inserted_at]]

    case Invoicing.list_sales_invoices!(%{}, scope: scope, query: query) do
      [invoice] -> invoice.inserted_at
      [] -> nil
    end
  end

  defp logo(%Organization{avatar_blob_id: nil}, _scope), do: nil

  defp logo(organization, scope) do
    organization |> Ash.load!([avatar_blob: [:url]], scope: scope) |> Map.fetch!(:avatar_blob)
  end

  defp count!(query, scope), do: Ash.count!(query, scope: scope)
end
