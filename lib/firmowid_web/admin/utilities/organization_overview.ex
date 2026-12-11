defmodule FirmowidWeb.Admin.Utilities.OrganizationOverview do
  @moduledoc """
  Facts about one organization for the superuser organizations list and its detail
  page: who owns it, who signed in last, how far it got with Firmowid (invoices, KSeF
  imports, the AI assistant) and where its billing comes from. Counts and dates only,
  never the content of the organization's documents.
  """

  alias Firmowid.Core
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing

  @typedoc "How far an organization got with Firmowid, in the order a new customer goes."
  @type stage :: :first_steps | :not_connected | :connected | :invoicing | :active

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
  Returns the stage the organization reached, from its overview (`load!/2`), its KSeF
  connection status and its count of synced bank accounts.
  """
  @spec stage(Organization.t(), atom(), non_neg_integer(), map(), DateTime.t()) :: stage()

  # How far the organization got, in the order a new customer goes: finishing the first
  # steps, connecting KSeF or a bank, issuing invoices, and still using Firmowid: someone
  # signed in or issued an invoice in the last 30 days. Companies from before the first
  # steps existed have not finished them, so invoices and connections are checked first.
  def stage(_org, _ksef_status, _bank_accounts_count, %{sales_invoices_count: count} = overview, now) when count > 0 do
    if recent?(overview.last_sales_invoice_at, now) or recent?(last_sign_in_at(overview), now),
      do: :active,
      else: :invoicing
  end

  def stage(_org, :connected, _bank_accounts_count, _overview, _now), do: :connected

  def stage(_org, _ksef_status, bank_accounts_count, _overview, _now) when bank_accounts_count > 0, do: :connected

  def stage(%{onboarding_completed_at: nil}, _ksef_status, _bank_accounts_count, _overview, _now), do: :first_steps

  def stage(_org, _ksef_status, _bank_accounts_count, _overview, _now), do: :not_connected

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
