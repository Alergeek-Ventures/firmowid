defmodule FirmowidWeb.Inbox.Utilities.CompanyQueue do
  @moduledoc """
  The company's inbox built once for everything that shows it.

  `FirmowidWeb.Inbox.Utilities.Queue` reads all open records of the company and matches payments to
  invoices, which takes too long to repeat on every page for the sidebar's badge. So the badge's
  number is kept for a few minutes and shared by everyone who sees the same items, until a record
  of the company changes (`Firmowid.Core.Notifiers.InboxChanged`). The inbox always builds its items
  anew and leaves their number here; what its first render built, the page that connects right after
  takes over.
  """

  alias Firmowid.Core
  alias Firmowid.Core.InboxSnooze
  alias Firmowid.Core.Notifiers.InboxChanged
  alias Firmowid.Core.Organization
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Books
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  @cache :inbox

  # Some items change with time alone or with records that announce no change.
  @count_ms to_timeout(minute: 5)

  # From the first render to the page's connection.
  @handover_ms to_timeout(second: 20)

  @type built :: %{
          items: [Item.t()],
          put_aside: [{Item.t(), InboxSnooze.t()}]
        }

  @doc "Builds the items waiting and those put aside."
  @spec build(Ash.Scope.t(), Organization.t(), Date.t()) :: built()
  def build(scope, organization, today) do
    started_at = System.monotonic_time()

    {items, put_aside} = read(scope, organization, today)

    Cachex.put(@cache, count_key(scope, organization), {started_at, Queue.count(items)}, expire: @count_ms)

    %{items: items, put_aside: put_aside}
  end

  @doc "The same, left for `take_over/3` too."
  @spec build_for_handover(Ash.Scope.t(), Organization.t(), Date.t()) :: built()
  def build_for_handover(scope, organization, today) do
    started_at = System.monotonic_time()
    built = build(scope, organization, today)
    Cachex.put(@cache, handover_key(scope, today), {started_at, built}, expire: @handover_ms)
    built
  end

  @doc "What this member's first render just built, unless a record changed since; else built anew."
  @spec take_over(Ash.Scope.t(), Organization.t(), Date.t()) :: built()
  def take_over(scope, organization, today) do
    with {:ok, {started_at, built}} <- Cachex.take(@cache, handover_key(scope, today)),
         false <- InboxChanged.changed_since?(scope.tenant, started_at) do
      built
    else
      _none_or_changed -> build(scope, organization, today)
    end
  end

  @doc "How many items wait, for the badge. Employees have no company layer."
  @spec count(Ash.Scope.t(), Organization.t(), Date.t()) :: non_neg_integer()
  def count(%{actor: %{member: %{role: :employee}}}, _organization, _today), do: 0

  def count(scope, organization, today) do
    key = count_key(scope, organization)

    # Pages that ask at the same time wait for one build.
    case Cachex.fetch(@cache, key, fn _key ->
           started_at = System.monotonic_time()
           {:commit, {started_at, waiting(scope, organization, today)}, expire: @count_ms}
         end) do
      {:error, error} ->
        raise error

      {:commit, {_started_at, count}} ->
        count

      {:ok, {started_at, count}} ->
        if InboxChanged.changed_since?(scope.tenant, started_at) do
          Cachex.del(@cache, key)
          count(scope, organization, today)
        else
          count
        end
    end
  end

  defp waiting(scope, organization, today) do
    {items, _put_aside} = read(scope, organization, today)
    Queue.count(items)
  end

  # A page open for long holds the company as it was when it opened.
  defp read(scope, organization, today) do
    organization = Core.get_organization!(organization.id, scope: scope)

    {items, put_aside} =
      :company |> Queue.items(scope, organization, today) |> Queue.split_put_aside(scope)

    # Offered for the costs still waiting, so it is built after those put aside are out.
    put_aside_ids = [scope: scope] |> Core.list_inbox_snoozes!() |> Enum.map(& &1.item_id)

    {offer, offer_put_aside} =
      if AssistantNavigation.available?(organization),
        do: items |> Books.arrived_late_offer(put_aside_ids) |> Queue.split_put_aside(scope),
        else: {[], []}

    {offer ++ items, offer_put_aside ++ put_aside}
  end

  # The items depend on the role, and new terms wait for the owner alone.
  defp count_key(%{actor: %{id: user_id, member: %{role: role}}, tenant: organization_id}, organization),
    do: {:count, organization_id, role, organization.owner_id == user_id}

  # Items carry texts in the member's language.
  defp handover_key(scope, today),
    do: {:handover, scope.tenant, scope.actor.id, Gettext.get_locale(Firmowid.Gettext), today}
end
