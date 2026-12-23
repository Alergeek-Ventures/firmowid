defmodule FirmowidWeb.Inbox.Hooks.LiveQueue do
  @moduledoc """
  Keeps the inbox and the sidebar's inbox badge current while the page is open.

  Pages of members subscribe to `Firmowid.Core.Notifiers.InboxChanged`.
  Changes arriving close together, like a batch of imported invoices, are
  gathered into one `:inbox_refresh` shortly after the first; the sidebar then
  reloads its badge, and the inbox page receives the message itself to reload
  its queue.
  """

  alias Firmowid.Core.Notifiers.InboxChanged
  alias FirmowidWeb.Inbox.Components.SidebarNav
  alias FirmowidWeb.Inbox.Views.Index
  alias Phoenix.LiveView

  # Long enough to gather a burst of changes, short enough to feel immediate.
  @gather_ms 500

  # Changes that keep coming, as when a bank or KSeF syncs, refresh the page this often.
  @between_ms to_timeout(second: 5)

  # Overdue invoices and expiring connections change with time alone, without
  # any write to tell about it.
  @tick_ms to_timeout(minute: 5)

  @doc false
  @spec on_mount(:default, map(), map(), LiveView.Socket.t()) :: {:cont, LiveView.Socket.t()}
  def on_mount(:default, _params, _session, socket) do
    case socket.assigns[:current_user] do
      %{member: %{organization_id: organization_id}} when is_binary(organization_id) ->
        if LiveView.connected?(socket) do
          InboxChanged.subscribe(organization_id)
          Process.send_after(self(), :inbox_tick, @tick_ms)
          {:cont, LiveView.attach_hook(socket, :inbox_live_queue, :handle_info, &handle_info/2)}
        else
          {:cont, socket}
        end

      _no_member ->
        {:cont, socket}
    end
  end

  defp handle_info({:inbox_changed, kind, node}, socket) do
    if kind == :company and node != node(),
      do: InboxChanged.remember(socket.assigns.current_user.member.organization_id)

    if !socket.private[:inbox_refresh?],
      do: Process.send_after(self(), :inbox_refresh, wait_ms(socket))

    {:halt, LiveView.put_private(socket, :inbox_refresh?, true)}
  end

  # The page reloads first and leaves its count to the badge, which gets its message after.
  defp handle_info(:inbox_refresh, socket) do
    LiveView.send_update(SidebarNav, id: SidebarNav.id(), refresh: true)

    socket =
      socket
      |> LiveView.put_private(:inbox_refresh?, false)
      |> LiveView.put_private(:inbox_refreshed_at, System.monotonic_time(:millisecond))

    if socket.view == Index, do: {:cont, socket}, else: {:halt, socket}
  end

  defp handle_info(:inbox_tick, socket) do
    Process.send_after(self(), :inbox_tick, @tick_ms)
    LiveView.send_update(SidebarNav, id: SidebarNav.id(), refresh: true)
    if socket.view == Index, do: {:cont, socket}, else: {:halt, socket}
  end

  defp handle_info(_message, socket), do: {:cont, socket}

  defp wait_ms(socket) do
    case socket.private[:inbox_refreshed_at] do
      nil ->
        @gather_ms

      refreshed_at ->
        max(@gather_ms, refreshed_at + @between_ms - System.monotonic_time(:millisecond))
    end
  end

  @doc """
  Drops the announced changes of the company's records that this page has not handled yet, among
  them those it just made itself. Called right before the page reloads its queue, which then
  shows them all.
  """
  @spec forget_company_changes() :: :ok
  def forget_company_changes do
    receive do
      {:inbox_changed, :company, node} when node == node() -> forget_company_changes()
    after
      0 -> :ok
    end
  end
end
