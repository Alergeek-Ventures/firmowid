defmodule FirmowidWeb.Admin.Utilities.OrganizationOverview do
  @moduledoc """
  Facts about organizations for the superuser organizations list and the detail page of one:
  who owns it, who signed in last, how far it got with Firmowid (bank, invoices, KSeF
  imports, the AI assistant) and where its billing comes from. Counts and dates only, never
  the content of the organization's documents.
  """

  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.Organization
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

  @organization_loads [
    :bank_connected?,
    :bank_consent_expired?,
    :syncing_bank_accounts_count,
    :last_sales_invoice_at
  ]

  @doc "Returns the overview of one organization with its usage counts."
  @spec load!(Organization.t(), map()) :: map()
  def load!(%Organization{} = organization, actor) do
    scope = %Firmowid.Scope{actor: actor, tenant: organization.id}

    [organization]
    |> load_all!(actor)
    |> Map.fetch!(organization.id)
    |> Map.merge(%{
      sales_invoices_count: count!(Invoicing.query_to_list_sales_invoices(%{}, scope: scope), scope),
      ksef_cost_invoices_count:
        count!(
          Invoicing.query_to_list_cost_invoices(%{is_ksef_imported: true}, scope: scope),
          scope
        ),
      assistant_connections_count: count!(OauthConsent.query_to_list(%{}, scope: scope), scope)
    })
  end

  @doc """
  Returns the owner, the latest sign-in, the bank connection and the latest sales invoice of
  every given organization, keyed by its id. The number of queries does not grow with the
  number of organizations.
  """
  @spec load_all!([Organization.t()], map()) :: %{Ash.UUID.t() => map()}
  def load_all!(organizations, %{system_role: :superuser} = actor) do
    members =
      organizations
      |> Enum.map(& &1.id)
      |> Core.list_active_members_in_organizations!(actor: actor)
      |> Enum.group_by(& &1.organization_id)

    logos = logos(organizations, actor)

    organizations
    |> Ash.load!(@organization_loads, actor: actor)
    |> Map.new(fn organization ->
      users =
        for member <- Map.get(members, organization.id, []), do: %{member.user | member: member}

      {organization.id,
       %{
         logo: logos[organization.avatar_blob_id],
         owner: Enum.find(users, &(&1.id == organization.owner_id)),
         active_users_count: length(users),
         last_sign_in: last_sign_in(users),
         bank: %{
           status: bank_status(organization),
           synced_accounts_count: organization.syncing_bank_accounts_count
         },
         last_sales_invoice_at: organization.last_sales_invoice_at
       }}
    end)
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

  defp bank_status(%{syncing_bank_accounts_count: count}) when count > 0, do: :connected
  defp bank_status(%{bank_connected?: false}), do: :not_connected
  # Among several broken banks the expired one is what the customer can renew.
  defp bank_status(%{bank_consent_expired?: true}), do: :expired
  defp bank_status(_organization), do: :disconnected

  defp logos(organizations, actor) do
    ids = for %{avatar_blob_id: id} when not is_nil(id) <- organizations, do: id

    [actor: actor, load: [:url], query: [filter: [id: [in: ids]]]]
    |> Blob.read_global!()
    |> Map.new(&{&1.id, &1})
  end

  defp count!(query, scope), do: Ash.count!(query, scope: scope)
end
