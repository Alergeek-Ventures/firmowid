defmodule FirmowidWeb.Inbox.Views.Index do
  @moduledoc """
  The inbox: what has to be settled to close the month, in sections by deadline, next to the
  member's session, who works today and this month's numbers. The session is started and
  stopped right here.

  `?warstwa=ty` shows the member's own layer instead of the company's; members
  without the company layer always see their own.

  A row opens in place on what stands behind the item, one at a time, and most items are settled
  right from it. Above the queue the items are filtered by category, several at once if needed;
  the search narrows them further. A long section unfolds its rest in place. What is open,
  unfolded and filtered holds while the page stays open, live updates included, and resets when
  the layer changes.

  An item that can wait is put aside for the whole company from its open row, for some days or
  for good (`Firmowid.Core.InboxSnooze`). Those put
  aside until a day are counted next to the title; clicking the count swaps the
  queue for their list, and the title brings the queue back. There each can be
  brought back at once or removed for good. Every such step can be undone from
  its toast.

  Under the company's queue sit the actions the organization does most often
  (`FirmowidWeb.Inbox.Utilities.Shortcuts`); a cost invoice from outside KSeF
  is uploaded right from its tile. The invoice a transfer misses is added in the transfer's open
  row, which then tells what was read (`FirmowidWeb.Inbox.Utilities.Queue.AddedInvoices`).

  A file that could not be read is read again or replaced by a better one right from its row.

  Administrators can switch the company's queue for a calendar of its dates (`?widok=kalendarz`),
  which takes the whole width: the weeks ahead, or the month in `miesiac`
  (`FirmowidWeb.Inbox.Utilities.CompanyCalendar`).
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Inbox.Components.CompanyCalendar
  import FirmowidWeb.Inbox.Components.Header

  import FirmowidWeb.Inbox.Components.ItemActions,
    only: [better_file_form: 1, decision_confirmation: 1, snooze_sheet: 1]

  import FirmowidWeb.Inbox.Components.MonthFigures
  import FirmowidWeb.Inbox.Components.PutAsideList
  import FirmowidWeb.Inbox.Components.QueueSection
  import FirmowidWeb.Inbox.Components.SessionPanel
  import FirmowidWeb.Inbox.Components.ShortcutButtons

  import FirmowidWeb.Inbox.Components.TeamPresence,
    only: [office_panel: 1, office_summary: 1, team_today: 1]

  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [guard_upload_progress: 2]
  import FirmowidWeb.Management.Components.ListToolbar, only: [search_empty_state: 1]
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Invalid
  alias Ash.Notifier.Notification
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Core.LegalForm
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker.DayWorkplace
  alias Firmowid.Timetracker.Session
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Core.Toast
  alias FirmowidWeb.Inbox.Components.SidebarNav
  alias FirmowidWeb.Inbox.Hooks.LiveQueue
  alias FirmowidWeb.Inbox.Utilities.CompanyCalendar
  alias FirmowidWeb.Inbox.Utilities.CompanyQueue
  alias FirmowidWeb.Inbox.Utilities.Decisions
  alias FirmowidWeb.Inbox.Utilities.Navigation
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.AddedInvoices
  alias FirmowidWeb.Inbox.Utilities.Shortcuts
  alias FirmowidWeb.Invoicing.Components.CostInvoiceUpload
  alias Phoenix.Socket.Broadcast

  # The open search may need the room of the assistant's label (see `Header.folding_search/1`):
  # the button becomes its 32px icon, easing with the field; the label stays for screen readers.
  @fold_assistant "md:gap-0 md:group-data-search-fold/header:group-has-[input[type=search]:is(:focus,:not(:placeholder-shown))]/header:h-8"
  @fold_assistant_company "md:gap-0 md:group-data-search-fold/header:group-has-[input[type=search]:is(:focus,:not(:placeholder-shown))]/header:size-7.5 md:group-data-search-fold/header:group-has-[input[type=search]:is(:focus,:not(:placeholder-shown))]/header:px-0"
  @fold_assistant_label "grid grid-cols-[1fr] transition-[grid-template-columns] duration-200 ease-out motion-reduce:transition-none md:group-data-search-fold/header:group-has-[input[type=search]:is(:focus,:not(:placeholder-shown))]/header:grid-cols-[0fr]"

  # Rows a section shows before "Show N more".
  @folded 10

  # Rows an opened group shows, and how many more "Show N more" adds: transfers without an invoice
  # gather for years, and a page of thousands of rows stalls the browser.
  @group_page 50

  # More names than fit the group's row on the widest page.
  @group_names 30

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: pgettext("sidebar", "Inbox"),
       # The page sets its own padding (32px top and bottom, 40px at the sides).
       no_padding: true,
       items: [],
       put_aside: [],
       shortcuts: [],
       fresh: MapSet.new(),
       query: "",
       open: nil,
       chosen: MapSet.new(),
       expanded: MapSet.new(),
       group_shown: @group_page,
       showing_put_aside: false,
       swapped: false,
       # The transfer whose invoice is being chosen or sent, those whose files sent from here are being read,
       # and the files added to transfers: those being read and all this page knows of
       # (`t:AddedInvoices.files/0`).
       adding_to: nil,
       awaited: MapSet.new(),
       reading: %{},
       added: %{}
     )
     |> allow_cost_invoice_upload()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    layer =
      if socket.assigns.current_user.member.role == :employee,
        do: :me,
        else: Navigation.parse_layer(params["warstwa"])

    view = Navigation.parse_view(params["widok"])
    # The first load has nothing to fade from, and the layers dissolve on their own.
    switching? = socket.assigns[:layer] == layer and socket.assigns.view != view

    # Neither the other view nor another month changes the items, whose changes come on their own
    # (`LiveQueue`), so only the calendar is read, and the switch answers at once.
    same_items? =
      switching? or
        (socket.assigns[:layer] == layer and socket.assigns.calendar_month != params["miesiac"])

    socket =
      if socket.assigns[:layer] == layer,
        do: socket,
        else:
          assign(socket,
            query: "",
            open: nil,
            chosen: MapSet.new(),
            expanded: MapSet.new(),
            group_shown: @group_page,
            showing_put_aside: false,
            swapped: false,
            shortcuts: shortcuts(socket, layer)
          )

    socket =
      socket
      |> assign(
        fresh: MapSet.new(),
        view: view,
        calendar_month: params["miesiac"]
      )
      |> then(&if(same_items?, do: assign_calendar(&1), else: load(&1, layer)))

    if switching?,
      do: {:noreply, push_event(socket, "cross-fade", %{}, dispatch: :before)},
      else: {:noreply, socket}
  end

  # The upload tile and the upload in a transfer's row are offered to the members who may add cost
  # invoices; they also see on the tile the files still on their way and hear when one could not
  # be read.
  defp allow_cost_invoice_upload(socket) do
    if Ash.can?({CostInvoice, :create}, socket.assigns.current_user) do
      if connected?(socket) do
        for event <- ["created", "updated", "destroyed"],
            do: Endpoint.subscribe("blob:#{event}:#{socket.assigns.current_org.id}")
      end

      upload_options =
        [progress: guard_upload_progress(&handle_progress/3, :ash_scope)] ++
          CostInvoiceUpload.upload_options()

      one_file = Keyword.put(upload_options, :max_entries, 1)

      socket
      |> assign(better_file_for: nil, replaced_file_id: nil)
      |> allow_upload(:file, upload_options)
      |> allow_upload(:transfer_invoice, one_file)
      |> allow_upload(:better_file, one_file)
      |> CostInvoiceUpload.assign_counts()
    else
      socket
    end
  end

  # What the organization does most often is read once per layer: it does not
  # change while the page stays open.
  defp shortcuts(socket, :company), do: Shortcuts.for_company(socket.assigns.ash_scope, DateTime.utc_now())

  defp shortcuts(_socket, :me), do: []

  defp handle_progress(:file, _entry, socket) do
    with {[_ | _] = entries, []} <- uploaded_entries(socket, :file),
         do: socket |> CostInvoiceUpload.consume(entries) |> toast_reading()

    {:noreply, CostInvoiceUpload.assign_counts(socket)}
  end

  defp handle_progress(:better_file, _entry, socket) do
    case uploaded_entries(socket, :better_file) do
      {[_ | _] = entries, []} ->
        socket
        |> CostInvoiceUpload.consume(entries, replaces: socket.assigns.replaced_file_id)
        |> toast_reading()

        socket |> CostInvoiceUpload.assign_counts() |> refresh_queue()

      _still_sending ->
        {:noreply, socket}
    end
  end

  defp handle_progress(:transfer_invoice, _entry, socket) do
    case uploaded_entries(socket, :transfer_invoice) do
      {[_ | _] = entries, []} ->
        transaction_id = socket.assigns.adding_to

        files =
          socket
          |> CostInvoiceUpload.consume_for_transaction(entries, transaction_id)
          |> Enum.flat_map(fn
            {:ok, %Blob{id: id}} -> [id]
            {:ok, {:existing_cost_invoice, %{blob_id: id}}} -> [id]
            _read_already_or_failed -> []
          end)

        socket
        |> remember_files(%{transaction_id => files})
        |> update(:awaited, &MapSet.put(&1, transaction_id))
        |> refresh_queue()

      _in_progress ->
        {:noreply, socket}
    end
  end

  defp toast_reading(results) do
    if Enum.any?(results, &match?({:ok, %Blob{}}, &1)) do
      LiveToast.send_toast(
        :info,
        gettext("The files are being processed and will be available in Firmowid in a few moments.")
      )
    end
  end

  # From here on the file belongs to its row, also when the button of another one is clicked.
  defp file_chosen(socket, ["better_file"]), do: assign(socket, :replaced_file_id, socket.assigns.better_file_for)

  # A transfer settled while the file was being chosen takes none.
  defp file_chosen(%{assigns: %{adding_to: id}} = socket, ["transfer_invoice"]) do
    if Enum.any?(socket.assigns.items, &(is_map_key(&1, :invoice_for) and &1.invoice_for == id)) do
      socket
    else
      Enum.reduce(
        socket.assigns.uploads.transfer_invoice.entries,
        socket,
        &cancel_upload(&2, :transfer_invoice, &1.ref)
      )
    end
  end

  defp file_chosen(socket, _files_of_the_tile), do: socket

  # A file was sent, read or could not be read.
  @impl true
  def handle_info(%Broadcast{payload: %Notification{} = notification}, socket) do
    CostInvoiceUpload.toast_failure(notification)
    socket = CostInvoiceUpload.assign_counts(socket)

    case notification.data do
      %Blob{processing_target: :cost_invoice} -> {:noreply, follow_files(socket)}
      _other_file -> {:noreply, socket}
    end
  end

  # Something the inbox shows changed elsewhere (see `FirmowidWeb.Inbox.Hooks.LiveQueue`).
  def handle_info(:inbox_refresh, socket), do: {:noreply, reload(socket)}

  # Overdue invoices and expiring connections change with time alone (see
  # `FirmowidWeb.Inbox.Hooks.LiveQueue`).
  def handle_info(:inbox_tick, socket), do: {:noreply, reload(socket)}

  # Once a transfer's file is read, its item leaves with the invoice or asks about it.
  defp follow_files(%{assigns: %{reading: before}} = socket) do
    socket = assign_reading(socket)

    if Enum.all?(Map.keys(before), &is_map_key(socket.assigns.reading, &1)) do
      socket
    else
      {:noreply, socket} = refresh_queue(socket)
      socket
    end
  end

  # Tells whoever added a file that its transfer left the inbox with the invoice.
  defp tell_matched(socket) do
    {awaited, read} =
      Enum.split_with(socket.assigns.awaited, &is_map_key(socket.assigns.reading, &1))

    if read != [] and
         Finances.list_transactions!(%{ids: read, reconciliation: :matched},
           scope: socket.assigns.ash_scope
         ) != [],
       do: LiveToast.send_toast(:success, gettext("Payment matched."))

    assign(socket, :awaited, MapSet.new(awaited))
  end

  defp assign_reading(%{assigns: %{uploads: %{transfer_invoice: _upload}}} = socket) do
    reading = AddedInvoices.reading(socket.assigns.ash_scope)
    socket |> assign(:reading, reading) |> remember_files(reading)
  end

  defp assign_reading(socket), do: socket

  defp remember_files(socket, files),
    do: update(socket, :added, &Map.merge(&1, files, fn _id, known, new -> Enum.uniq(new ++ known) end))

  defp toggle(set, value), do: if(value in set, do: MapSet.delete(set, value), else: MapSet.put(set, value))

  # The group of the item with this id; none for an id of a group.
  defp group_of(id, items) do
    item = Enum.find(items, &(&1.id == id))
    item && Queue.group_id(item)
  end

  # The transfers of earlier months are put aside by the id of the row they share.
  defp waits?(id, items), do: Enum.any?(items, &(&1.id == id or (&1.section == :earlier and Queue.group_id(&1) == id)))

  defp undo(id, nil, scope) do
    with %{} = snooze <- Core.get_inbox_snooze!(id, scope: scope, not_found_error?: false),
         do: Core.restore_inbox_item!(snooze, scope: scope)
  end

  defp undo(id, days, scope), do: Core.snooze_inbox_item!(id, String.to_integer(days), scope: scope)

  # Reloads the current layer and marks the items that were not there before,
  # so the page can point them out.
  defp reload(socket) do
    seen = MapSet.new(socket.assigns.items, & &1.id)
    socket = load(socket, socket.assigns.layer)

    assign(
      socket,
      :fresh,
      for(item <- socket.assigns.items, item.id not in seen, into: MapSet.new(), do: item.id)
    )
  end

  defp load(socket, layer) do
    scope = socket.assigns.ash_scope
    today = socket.assigns.timezone |> DateTime.now!() |> DateTime.to_date()

    socket =
      case layer do
        :company ->
          assign(socket,
            month: Queue.month(scope, today),
            month_duration: nil,
            session: nil,
            last_session: nil,
            workplace: nil
          )

        :me ->
          {:ok, session} = Session.get_current(scope: scope, load: [:project])

          {:ok, last_session} =
            Session.most_recent(scope: scope, not_found_error?: false, load: [:project])

          workplace = DayWorkplace.get_current!(today, scope: scope)

          assign(socket,
            month: [],
            month_duration: Session.month_duration!(today, scope: scope),
            session: session,
            last_session: continue_from(last_session, workplace),
            workplace: workplace
          )
      end

    socket
    |> assign(layer: layer, today: today, presence: Session.team_presence!(today, scope: scope))
    |> assign_items()
    |> assign_calendar()
  end

  # The dates of the whole company, its people's and its taxes, are for administrators.
  defp assign_calendar(socket) do
    %{layer: layer, view: view, today: today, ash_scope: scope} =
      socket.assigns

    calendar? = layer == :company and scope.actor.member.role == :admin

    calendar =
      if calendar? and view == :calendar,
        do:
          CompanyCalendar.build(
            scope,
            today,
            socket.assigns.calendar_month
            |> Navigation.parse_calendar_month()
            |> CompanyCalendar.clamp(today)
          )

    assign(socket, calendar?: calendar?, calendar: calendar)
  end

  defp assign_items(socket) do
    # What is read now has every change announced so far.
    LiveQueue.forget_company_changes()

    %{items: items, put_aside: put_aside} = build(socket)

    # Read before the invoices, so that a file done in between is only shown as still being read.
    socket = socket |> assign_reading() |> tell_matched()

    items =
      AddedInvoices.offer(
        items,
        Map.drop(socket.assigns.added, Map.keys(socket.assigns.reading)),
        socket.assigns.ash_scope
      )

    all_items = items ++ Enum.map(put_aside, fn {item, _snooze} -> item end)

    # Items hidden for good are not listed anywhere. The ids are kept across reloads, so a toast
    # still undoes its step after a layer switch, or after the item left the queue.
    assign(socket,
      item_ids:
        MapSet.union(
          Map.get(socket.assigns, :item_ids, MapSet.new()),
          MapSet.new(all_items, & &1.id)
        ),
      items: items,
      open: still_open(socket.assigns.open, items, socket.assigns.items),
      put_aside: Enum.filter(put_aside, fn {_item, snooze} -> snooze.until end)
    )
  end

  # The page is rendered twice when it opens, and its connection takes over what the first render
  # built.
  defp build(%{assigns: %{layer: :company} = assigns} = socket) do
    %{ash_scope: scope, current_org: organization, today: today} = assigns

    cond do
      !connected?(socket) -> CompanyQueue.build_for_handover(scope, organization, today)
      !Map.has_key?(assigns, :item_ids) -> CompanyQueue.take_over(scope, organization, today)
      true -> CompanyQueue.build(scope, organization, today)
    end
  end

  defp build(%{assigns: %{layer: :me, ash_scope: scope, current_org: organization, today: today}}) do
    {items, put_aside} =
      :me |> Queue.items(scope, organization, today) |> Queue.split_put_aside(scope)

    %{items: items, put_aside: put_aside}
  end

  # A settled item closes; one from a group leaves the group open.
  defp still_open(nil, _items, _before), do: nil

  defp still_open(open, items, before) do
    if Enum.any?(items, &(open in [&1.id, Queue.group_id(&1)])),
      do: open,
      else: group_of(open, before)
  end

  @impl true
  def handle_event("toggle_section", %{"section" => section}, socket) do
    section = Enum.find(Queue.sections(), &(Atom.to_string(&1) == section))
    {:noreply, update(socket, :expanded, &toggle(&1, section))}
  end

  def handle_event("show_more_in_group", _params, socket),
    do: {:noreply, update(socket, :group_shown, &(&1 + @group_page))}

  def handle_event("toggle_category", %{"category" => category}, socket) do
    category = Enum.find(Queue.categories(), &(Atom.to_string(&1) == category))
    {:noreply, update(socket, :chosen, &toggle(&1, category))}
  end

  # One item is open at a time; a group is open while it or any item in it is.
  def handle_event("toggle_item", %{"id" => id}, socket) do
    %{open: open, items: items} = socket.assigns
    close? = id in [open, group_of(open, items)]

    {:noreply, assign(socket, :open, if(close?, do: group_of(id, items), else: id))}
  end

  def handle_event("search", %{"q" => query}, socket), do: {:noreply, assign(socket, :query, String.trim(query))}

  # The calendar's arrows. They step from the month the server is on, so that quick clicks all
  # count.
  def handle_event("calendar_step", %{"step" => step}, %{assigns: %{calendar: %{month: month}, today: today}} = socket) do
    {previous, next} = CompanyCalendar.neighbours(month, today)
    target = if step == "next", do: next, else: previous

    if CompanyCalendar.reachable?(target, today),
      do: {:noreply, push_patch(socket, to: Navigation.calendar_path(target))},
      else: {:noreply, socket}
  end

  # A step that comes after the calendar was closed.
  def handle_event("calendar_step", _params, socket), do: {:noreply, socket}

  # The title and the count of items put aside switch between the queue and
  # their list; `swapped` lets the new one fade in, which the first load skips.
  def handle_event("show_put_aside", _params, socket),
    do: {:noreply, assign(socket, showing_put_aside: socket.assigns.put_aside != [], swapped: true)}

  def handle_event("show_queue", _params, socket), do: {:noreply, assign(socket, showing_put_aside: false, swapped: true)}

  # The files upload on their own; `handle_progress/3` takes them from there.
  def handle_event("upload", params, socket) do
    socket =
      socket
      |> file_chosen(params["_target"])
      |> CostInvoiceUpload.cancel_rejected()
      |> CostInvoiceUpload.cancel_rejected(:transfer_invoice)
      |> CostInvoiceUpload.cancel_rejected(:better_file)

    {:noreply, CostInvoiceUpload.assign_counts(socket)}
  end

  def handle_event("choose_invoice", %{"transaction_id" => id}, socket), do: {:noreply, assign(socket, :adding_to, id)}

  # The browser opens the file picker with the same click.
  def handle_event("choose_better_file", %{"id" => id}, socket) do
    file_id = Enum.find_value(socket.assigns.items, &(&1.id == id && &1[:better_file_for]))
    {:noreply, assign(socket, :better_file_for, file_id)}
  end

  # Without `days` the item is put aside for good.
  def handle_event("snooze_item", %{"id" => id} = params, socket) do
    if waits?(id, socket.assigns.items) do
      days = params["days"] && String.to_integer(params["days"])
      Core.snooze_inbox_item!(id, days, scope: socket.assigns.ash_scope)
      put_aside_toast(id, days, socket.assigns.today)
    end

    refresh_queue(socket)
  end

  # Brought back from the list of items put aside; undoing puts it aside again
  # until the same day.
  def handle_event("restore_item", %{"id" => id}, socket) do
    scope = socket.assigns.ash_scope

    # The snooze is the company's, so a member brings back only an item of their own queue.
    # Someone else may have brought it back already; the refresh shows the queue as it is.
    with true <- id in socket.assigns.item_ids,
         %{} = snooze <- Core.get_inbox_snooze!(id, scope: scope, not_found_error?: false) do
      Core.restore_inbox_item!(snooze, scope: scope)

      restored_toast(id, days_left(snooze.until, socket))
    end

    refresh_queue(socket)
  end

  # Removed from the list of items put aside: it stays hidden for good.
  def handle_event("remove_item", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.put_aside, fn {item, _snooze} -> item.id == id end) do
      nil ->
        :ok

      {_item, snooze} ->
        Core.snooze_inbox_item!(id, nil, scope: socket.assigns.ash_scope)
        removed_toast(id, days_left(snooze.until, socket))
    end

    refresh_queue(socket)
  end

  # From the toast after a skipped invoice, whose policies say who may restore it.
  def handle_event("undo_item", %{"decision" => decision, "record_id" => id}, socket) do
    Decisions.undo(decision, id, socket.assigns.ash_scope)

    refresh_queue(socket)
  end

  # From a toast: puts the item back where it was, aside until a day (`days`)
  # or in the queue.
  def handle_event("undo_item", %{"id" => id} = params, socket) do
    # As in `snooze_item`: a member touches only an item of their own queue.
    if id in socket.assigns.item_ids, do: undo(id, params["days"], socket.assigns.ash_scope)

    refresh_queue(socket)
  end

  # Written only on the click, as it turns on the invoice's public link. The button's hook
  # (`CopyToClipboard`) copies the reply.
  def handle_event("copy_reminder", %{"id" => id}, socket) do
    invoice_id = Enum.find_value(socket.assigns.items, &(&1.id == id && &1[:reminder]))

    case invoice_id &&
           Invoicing.create_sales_invoice_payment_reminder(invoice_id,
             scope: socket.assigns.ash_scope
           ) do
      {:ok, %{text: text}} -> {:reply, %{text: text}, socket}
      # Paid, skipped or corrected since the page showed it.
      nil -> nothing_to_remind(socket)
      {:error, %Invalid{}} -> nothing_to_remind(socket)
    end
  end

  def handle_event("decide_item", %{"id" => id, "decision" => action}, socket) do
    decision =
      with %{actor: %{member: %{role: role}}} when role in [:admin, :accountant] <-
             socket.assigns.ash_scope,
           %{} = item <- Enum.find(socket.assigns.items, &(&1.id == id)) do
        Enum.find(Map.get(item, :decisions, []), &(Atom.to_string(&1.action) == action))
      else
        _ -> nil
      end

    case decision do
      nil ->
        LiveToast.send_toast(
          :info,
          gettext("This request is no longer waiting for a decision.")
        )

        {:noreply, socket}

      %{} ->
        case Decisions.take(decision, socket.assigns.ash_scope) do
          {:put_aside, days, message} ->
            Core.snooze_inbox_item!(id, days, scope: socket.assigns.ash_scope)
            LiveToast.send_toast(:success, message)
            refresh_queue(socket)

          {:done, message} ->
            LiveToast.send_toast(:success, message)
            refresh_queue(socket)

          {:go, path, message} ->
            {:noreply, socket |> put_flash(:success, message) |> push_navigate(to: path)}

          {:settled, message} ->
            LiveToast.send_toast(:info, message)
            refresh_queue(socket)

          {:skipped, message} ->
            undo_toast(message, %{decision: action, record_id: decision.record_id})
            refresh_queue(socket)

          {:error, _error} ->
            LiveToast.send_toast(
              :error,
              gettext("Could not save the decision. Open the request and try again.")
            )

            {:noreply, socket}
        end
    end
  end

  def handle_event("start_session", _params, %{assigns: %{session: nil, last_session: %{} = last}} = socket) do
    scope = socket.assigns.ash_scope

    case Session.get_current(scope: scope, load: [:project]) do
      # Another tab started one meanwhile: show it instead of starting a second.
      {:ok, %Session{} = running} ->
        session_changed({:ok, running}, socket)

      {:ok, nil} ->
        %{title: last.title, project_id: last.project_id, is_remote: last.is_remote}
        |> Session.start(scope: scope, load: [:project], context: %{analytics_source: :timer})
        |> session_changed(socket)
    end
  end

  # Stops the session running now, not the one this page loaded: another tab or
  # the auto-stop may have ended it, and stopping it again would move its end.
  def handle_event("stop_session", _params, %{assigns: %{session: %{}}} = socket) do
    [scope: socket.assigns.ash_scope]
    |> Session.stop_current()
    |> session_changed(socket)
  end

  # Changes the session running now: another tab or the auto-stop may have
  # ended the one this page shows, and a finished session keeps its workplace.
  # A member who marked today's workplace moves the mark along, so the team
  # presence and Start keep the new workplace once the session stops.
  def handle_event("set_workplace", %{"remote" => remote}, %{assigns: %{session: %{id: id}}} = socket) do
    scope = socket.assigns.ash_scope

    case Session.get_current(scope: scope, load: [:project]) do
      {:ok, %Session{id: ^id} = running} ->
        # The project stays the same, so the loaded one carries over.
        result =
          with {:ok, updated} <-
                 Session.edit_current_user_session(%{id: id, is_remote: remote == "true"},
                   scope: scope
                 ) do
            if socket.assigns.workplace,
              do: DayWorkplace.mark!(socket.assigns.today, updated.is_remote, scope: scope)

            {:ok, %{updated | project: running.project}}
          end

        session_changed(result, socket)

      {:ok, other} ->
        session_changed({:ok, other}, socket)
    end
  end

  # Without a running session, the member marks where they work today.
  def handle_event("mark_workplace", %{"remote" => remote}, socket) do
    %{ash_scope: scope, today: today} = socket.assigns
    workplace = DayWorkplace.mark!(today, remote == "true", scope: scope)

    {:noreply,
     assign(socket,
       workplace: workplace,
       last_session: continue_from(socket.assigns.last_session, workplace),
       presence: Session.team_presence!(today, scope: scope)
     )}
  end

  # A second click that arrives before the page shows the first one's result.
  def handle_event(event, _params, socket) when event in ["start_session", "stop_session", "set_workplace"],
    do: {:noreply, socket}

  defp nothing_to_remind(socket) do
    LiveToast.send_toast(:info, gettext("Already settled."))
    {:reply, %{}, assign_items(socket)}
  end

  # Days until a snooze ends, counted in the organization's days, so putting
  # the item aside again brings it back on the same day; as text, like the
  # menu's `days`.
  defp days_left(until, socket), do: days_left(until, socket.assigns.today, socket.assigns.timezone)

  @doc false
  @spec days_left(DateTime.t(), Date.t(), String.t()) :: String.t()
  def days_left(until, today, timezone) do
    until
    |> DateTime.shift_zone!(timezone)
    |> DateTime.to_date()
    |> Date.diff(today)
    |> max(1)
    |> to_string()
  end

  @doc """
  Toast after putting an item aside until a day, or after removing it for good
  without `days`.
  """
  @spec put_aside_toast(String.t(), pos_integer() | nil, Date.t()) :: String.t()
  def put_aside_toast(id, nil, _today), do: undo_toast(gettext("Item removed."), %{id: id})

  def put_aside_toast(id, days, today),
    do:
      undo_toast(gettext("Item put aside until %{date}.", date: Queue.short_date(Date.add(today, days), today)), %{id: id})

  @doc "Toast after bringing back an item that was aside for `days` more."
  @spec restored_toast(String.t(), String.t()) :: String.t()
  def restored_toast(id, days), do: undo_toast(gettext("Item is back in the inbox."), %{id: id, days: days})

  @doc """
  Toast after removing for good an item that was aside for `days` more.
  """
  @spec removed_toast(String.t(), String.t()) :: String.t()
  def removed_toast(id, days), do: undo_toast(gettext("Item removed."), %{id: id, days: days})

  # The undo goes back through the page (`undo_item`) and closes the toast.
  defp undo_toast(message, value) do
    LiveToast.send_toast(:success, message,
      action: fn assigns ->
        assigns = assign(assigns, :value, value)

        ~H"""
        <Toast.undo_action on_click={JS.push("undo_item", value: @value)} />
        """
      end
    )
  end

  defp refresh_queue(socket) do
    send_update(SidebarNav, id: SidebarNav.id(), refresh: true)

    {:noreply, socket |> assign_items() |> assign_calendar()}
  end

  # Start continues the last session from where the member marked they work today.
  defp continue_from(%Session{} = last, %DayWorkplace{is_remote: remote}), do: %{last | is_remote: remote}

  defp continue_from(last, _workplace), do: last

  # Reloads the page and the sidebar, which shows whether the session runs; the
  # session is assigned right away so a repeated click is ignored. A submitted
  # hours record or a project the member left blocks the change; the session
  # form in Czasośledź explains those.
  defp session_changed({:ok, session}, socket) do
    send_update(SidebarNav, id: SidebarNav.id(), refresh: true)

    {:noreply,
     socket
     |> assign(:session, if(session && is_nil(session.end_datetime), do: session))
     |> push_patch(to: Navigation.inbox_path(socket.assigns.layer))}
  end

  defp session_changed({:error, %error{}}, socket) when error in [Ash.Error.Forbidden, Invalid] do
    LiveToast.send_toast(
      :error,
      gettext("The session could not be changed here. Open Time tracking.")
    )

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    categories = Queue.categories(assigns.items)
    # A category whose last item was settled no longer filters.
    chosen =
      for {category, _count} <- categories,
          category in assigns.chosen,
          into: MapSet.new(),
          do: category

    assistant? = AssistantNavigation.available?(assigns.current_user.member.organization)

    assigns =
      assigns
      |> assign(layout(assigns, length(categories)))
      |> assign(
        categories: categories,
        assistant?: assistant?,
        assistant_panel?: assigns.layer == :company and !assigns[:hide_floating_assistant] and assistant?,
        chosen: chosen,
        amount_lane: amount_lane(assigns),
        shown: assigns.items |> matching(assigns.query) |> in_categories(chosen),
        folded: @folded,
        fold_assistant: fold_assistant(assigns.layer),
        fold_assistant_label: @fold_assistant_label,
        session?: assigns.layer == :me
      )

    assigns =
      assign(
        assigns,
        :sections,
        for {section, items} <- Queue.by_section(assigns.shown) do
          rows = rows(items, assigns)
          expanded? = section in assigns.expanded

          %{
            id: section,
            count: Queue.size(items),
            rows: if(expanded?, do: rows, else: Enum.take(rows, @folded)),
            more: max(length(rows) - @folded, 0),
            expanded?: expanded?
          }
        end
      )

    ~H"""
    <%!-- Dissolves in when the layer changes (see the sidebar's LayerSwitch hook). --%>
    <div
      data-layer-dissolve
      class="@container flex w-full flex-col gap-6 px-4 py-6 max-md:pt-3 max-md:pb-24 md:px-10 md:py-8"
    >
      <%!-- Outside the row whose button opens it, so that closing the row does not stop the file. --%>
      <form
        :if={assigns[:uploads][:transfer_invoice]}
        id="inbox-add-invoice"
        class="hidden"
        phx-change="upload"
        phx-submit="upload"
      >
        <.live_file_input upload={@uploads.transfer_invoice} />
      </form>
      <%!-- From 768px the company and date have their own line, and the title shares the next one
           with the buttons; too narrow for both, they drop under it. Opening the search changes no
           line: `data-search-row` (see `folding_search`) holds the header as it is at rest, and
           beside the title the field may come 12px close to it. On phones (Figma "Podgląd 390")
           the date and the title sit beside 48px buttons for the items put aside and the search,
           level with the title's foot and 4px from the edge; the assistant waits in the bar at
           the bottom. --%>
      <div class={["flex flex-col", if(@layer == :company, do: "gap-6", else: "gap-3")]}>
        <div class={["flex flex-col", @layer == :company && "gap-1"]}>
          <p class="truncate text-sm role-secondary max-md:hidden">
            {LegalForm.abbreviate(@current_org.name)} · {TimeFormatter.format_date(
              @today,
              "EEEE, d MMMM y"
            )}
          </p>
          <header class={[
            "group/header flex flex-wrap justify-between gap-x-10 gap-y-4 max-md:relative max-md:-mr-3 max-md:flex-nowrap max-md:items-end max-md:gap-2 md:data-[search-row=inline]:flex-nowrap md:data-[search-row=inline]:gap-x-3",
            if(@layer == :company, do: "items-end", else: "items-center")
          ]}>
            <div class={[
              "flex min-w-0 flex-col max-md:flex-1 md:max-w-full md:shrink-0",
              if(@layer == :company, do: "gap-1", else: "max-md:gap-0.5")
            ]}>
              <%!-- On phones as wide as the page: the buttons are beside the title below it.
                   The short weekday, without its dot, and no year: "śr, 11 listopada". --%>
              <p class="w-[calc(100vw-2rem)] truncate text-sm role-secondary md:hidden">
                {LegalForm.abbreviate(@current_org.name)} · {phone_date(@today)}
              </p>
              <h1 :if={@calendar} class="page-title">{pgettext("inbox view", "Calendar")}</h1>
              <.title
                :if={is_nil(@calendar)}
                greeting={greeting(@items)}
                put_aside={length(@put_aside)}
                showing_put_aside={@showing_put_aside?}
                layer={@layer}
              />
            </div>
            <div class="flex min-w-0 items-center gap-3 max-md:-mb-1.25 max-md:gap-0 md:group-data-[search-row=wrapped]/header:basis-full">
              <.put_aside_button
                :if={length(@put_aside) > 0 and is_nil(@calendar)}
                count={length(@put_aside)}
                showing_put_aside={@showing_put_aside?}
              />
              <.folding_search
                :if={is_nil(@calendar)}
                id="inbox-search"
                query={@query}
                placeholder={gettext("Search the inbox")}
                layer={@layer}
              />
              <.view_switch :if={@calendar?} calendar?={@calendar != nil} />
              <%!-- On the company layer it stands in for the launcher of the assistant's panel. --%>
              <.button
                :if={@assistant_panel?}
                id="inbox-open-assistant"
                type="button"
                size="small"
                variant="tertiary"
                class={["shrink-0 max-md:hidden", @fold_assistant]}
                data-assistant-button
                data-assistant-entry
                phx-click={JS.push("open", target: "#firmowid-assistant")}
              >
                <Lucideicons.message_square aria-hidden="true" />
                <span class={@fold_assistant_label} data-assistant-label>
                  <span class="overflow-hidden">
                    <span class="block pl-1.5">{gettext("Ask Firmowid")}</span>
                  </span>
                </span>
              </.button>
              <.link
                :if={!@assistant_panel?}
                kind="button"
                navigate={AssistantNavigation.page_path()}
                size="small"
                variant="tertiary"
                class={["shrink-0 max-md:hidden", @fold_assistant]}
                data-assistant-button
              >
                <Lucideicons.message_square aria-hidden="true" />
                <span class={@fold_assistant_label} data-assistant-label>
                  <span class="overflow-hidden">
                    <span class="block pl-1.5">{gettext("Ask Firmowid")}</span>
                  </span>
                </span>
              </.link>
            </div>
          </header>
        </div>
        <.category_filter
          :if={@filter_row? and is_nil(@calendar)}
          categories={@categories}
          chosen={@chosen}
        />
      </div>
      <%!-- With nothing waiting, the empty state stretches to end where the side panel ends.
           Beside the office panel it ends where the panel ends folded, so unfolding the people
           does not stretch it; the columns show once the panel has folded them (`.PresenceFit`). --%>
      <%!-- The calendar has no side column and takes the whole width. --%>
      <div
        id="inbox-columns"
        phx-hook=".SessionPlacement"
        class={[
          "group/columns grid grid-cols-1 gap-6 @3xl:gap-x-8",
          is_nil(@calendar) && "@3xl:grid-cols-[minmax(0,1fr)_17.5rem]",
          if(@items == [] and not office_fold?(assigns), do: "items-stretch", else: "items-start"),
          office_fold?(assigns) &&
            "opacity-0 transition-opacity duration-200 data-presence-fitted:opacity-100 motion-reduce:transition-none"
        ]}
      >
        <%!-- The member's session closes their queue; with nothing waiting it starts level with the side panel. --%>
        <div
          id="inbox-queue"
          style={@amount_lane}
          class={[
            "flex min-w-0 flex-col",
            @items == [] && @session? && !@showing_put_aside? && "@3xl:mt-7",
            office_fold?(assigns) && "@3xl:min-h-(--presence-folded-height)"
          ]}
        >
          <%!-- The legend stands in the place of the queue's filter; when the queue has none, below
               the calendar. --%>
          <.company_calendar
            :if={@calendar}
            calendar={@calendar}
            today={@today}
            legend_above?={@filter_row?}
          />
          <.calendar_legend :if={!@filter_row? and @calendar} calendar={@calendar} below? />
          <.put_aside_list
            :if={@showing_put_aside?}
            entries={@put_aside}
            today={@today}
            timezone={@timezone}
            class={[@swapped && "motion-safe:animate-dissolve"]}
            layer={@layer}
          />
          <%!-- Fades in when it comes back from the list of items put aside. --%>
          <div
            :if={!@showing_put_aside? and is_nil(@calendar)}
            id="inbox-queue-view"
            class={[
              "flex flex-1 flex-col gap-7 max-md:gap-6",
              @swapped && "motion-safe:animate-dissolve"
            ]}
          >
            <.all_done :if={@items == [] and not @session?} class="flex-1 justify-center" />
            <%!-- Only a phrase can leave nothing: a chosen category has at least one item. --%>
            <.search_empty_state
              :if={@items != [] and @shown == []}
              search={@query}
              search_id="inbox-search-form"
            >
              <:icon><Lucideicons.inbox class="text-grey-400" /></:icon>
            </.search_empty_state>
            <.queue_section
              :for={section <- @sections}
              :key={section.id}
              section={section}
              folded={@folded}
              today={@today}
              layer={@layer}
            />
            <.shortcut_buttons
              :if={@shortcuts != []}
              shortcuts={@shortcuts}
              upload={assigns[:uploads][:file]}
              uploading={assigns[:currently_uploading_count]}
              processing={assigns[:processing_blobs_count]}
            />
            <.session_panel :if={@session?} session={@session} last_session={@last_session} />
          </div>
        </div>
        <script :type={Phoenix.LiveView.ColocatedHook} name=".SessionPlacement">
          // Moves the member's session to the side column, in its compact form,
          // when the large card under the queue would end below the first
          // screen. Only with two columns: stacked on phones, it stays under the
          // queue.
          const GAP = 16
          const BOTTOM_GAP = 32

          export default {
            mounted() {
              this.onChange = () => this.place()
              window.addEventListener("resize", this.onChange)
              this.observer = new ResizeObserver(this.onChange)
              this.observer.observe(this.el)
              this.place()
              // Text set in a font that is still loading measures shorter.
              document.fonts.ready.then(() => this.place())
            },
            updated() { this.place() },
            destroyed() {
              window.removeEventListener("resize", this.onChange)
              this.observer.disconnect()
            },
            place() {
              const card = this.el.querySelector("#inbox-session")
              const lists = this.el.querySelectorAll("#inbox-queue-view > section > [id$=-list]")
              const twoColumns = getComputedStyle(this.el).gridTemplateColumns.split(" ").length > 1
              if (card && card.offsetParent) this.height = card.getBoundingClientRect().height
              let compact = false
              if (card && lists.length && twoColumns && this.el.querySelector("#inbox-session-compact")) {
                // The list's content height is the one it ends at, while rows
                // that arrive or fold still animate its box.
                const list = lists[lists.length - 1]
                const queueBottom = list.getBoundingClientRect().top + list.scrollHeight + window.scrollY
                compact = queueBottom + GAP + (this.height || 260) > window.innerHeight - BOTTOM_GAP
              }
              if (compact === this.el.hasAttribute("data-compact-session")) return
              if (compact) this.js().setAttribute(this.el, "data-compact-session", "")
              else this.js().removeAttribute(this.el, "data-compact-session")
            }
          }
        </script>
        <%!-- Starts level with the first card, below its section header (20px + 8px gap). --%>
        <aside
          :if={is_nil(@calendar)}
          class={[
            "flex flex-col max-md:gap-6",
            if(@layer == :company, do: "gap-6", else: "gap-2.5"),
            @below_header? && "@3xl:mt-7"
          ]}
        >
          <.session_panel
            :if={@session? and @items != []}
            session={@session}
            last_session={@last_session}
            compact
          />
          <.personal_month :if={@layer == :me} duration={@month_duration} today={@today} />
          <.month_list :if={@month != []} month={@month} />
          <.team_today
            :if={@layer == :me and @presence != []}
            presence={@presence}
            workplace={@workplace}
            markable={is_nil(@session)}
          />
          <.office_panel
            :if={@layer == :company and @presence != []}
            presence={@presence}
            fit_to={@items != [] && "inbox-queue"}
            layer={@layer}
          />
          <.office_summary :if={@layer == :company and @presence != []} presence={@presence} />
        </aside>
      </div>
      <%!-- On phones the way to the assistant floats in the bottom right corner. --%>
      <.button
        :if={@assistant_panel?}
        id="inbox-ask"
        type="button"
        variant="unstyled"
        aria-label={gettext("Ask Firmowid")}
        class={phone_ask_styles()}
        phx-click={JS.push("open", target: "#firmowid-assistant")}
      >
        <.figma_icon name="chat_bubble_left_ellipsis" class="size-6" />
      </.button>
      <.link
        :if={!@assistant_panel?}
        id="inbox-ask"
        kind="unstyled"
        navigate={AssistantNavigation.page_path()}
        aria-label={gettext("Ask Firmowid")}
        class={phone_ask_styles()}
      >
        <.figma_icon name="chat_bubble_left_ellipsis" class="size-6" />
      </.link>
      <.better_file_form :if={assigns[:uploads][:better_file]} upload={@uploads.better_file} />
      <%!-- Outside the rows: the lists clip what is in them. --%>
      <.decision_confirmation
        :for={item <- @shown}
        :if={!@showing_put_aside? and is_nil(@calendar) and Queue.primary_decision(item)[:confirm]}
        :key={item.id}
        item={item}
      />
      <.snooze_sheet
        :for={item <- @shown}
        :if={item.id == @open and !item[:permanent?] and !@showing_put_aside? and is_nil(@calendar)}
        item={item}
        today={@today}
      />
      <%= for section <- @sections, %{put_aside: %{} = item, open?: true} <- section.rows do %>
        <.snooze_sheet
          :if={!@showing_put_aside? and is_nil(@calendar)}
          item={item}
          today={@today}
        />
      <% end %>
    </div>
    """
  end

  defp phone_ask_styles,
    do:
      "fixed right-4 bottom-[calc(1rem+env(safe-area-inset-bottom))] z-30 flex size-14 items-center justify-center rounded-full bg-black text-white shadow-floating md:hidden [body:has(:is(input,textarea):focus)_&]:hidden"

  # The company's rows have one lane for amounts (`ItemRow`), 88px wide; an amount that would
  # not fit widens it for every row. Estimated from the text: 14px tabular digits are under 9px,
  # the spaces and the comma under 5px.
  defp amount_lane(%{layer: :company} = assigns) do
    widest =
      (assigns.items ++ Enum.map(assigns.put_aside, &elem(&1, 0)))
      |> Enum.map(&amount_width/1)
      |> Enum.max(fn -> 0 end)

    if widest > 88, do: "--inbox-amount-lane: #{widest}px"
  end

  defp amount_lane(_assigns), do: nil

  defp amount_width(%{amount: amount} = item) when is_binary(amount) do
    text = if item[:income?], do: "+" <> amount, else: amount
    narrow = length(Regex.scan(~r/[\s,.]/u, text))

    (String.length(text) - narrow) * 9 + narrow * 5
  end

  defp amount_width(_item), do: 0

  # The calendar keeps the room above the queue, so that the switch moves neither the header nor
  # what starts under it.
  defp layout(assigns, category_count) do
    # The last item brought back or removed closes the list.
    put_aside_open? = assigns.showing_put_aside and assigns.put_aside != []

    %{
      showing_put_aside?: put_aside_open? and is_nil(assigns.calendar),
      filter_row?: assigns.layer == :company and category_count > 1 and not put_aside_open?,
      below_header?: assigns.items != [] or assigns.layer == :me or put_aside_open?
    }
  end

  defp fold_assistant(:company), do: @fold_assistant_company
  defp fold_assistant(:me), do: @fold_assistant

  defp phone_date(date) do
    weekday = date |> TimeFormatter.format_date("EEE") |> String.trim_trailing(".")
    "#{weekday}, #{TimeFormatter.format_date(date, "d MMMM")}"
  end

  # With nothing waiting, the empty state follows the office panel, which folds
  # its people on the client (see `.PresenceFit`).
  # Not in the calendar, which has no office panel to show the columns again.
  defp office_fold?(assigns),
    do: is_nil(assigns.calendar) and assigns.items == [] and assigns.layer == :company and assigns.presence != []

  # The rows of `queue_section/1`.
  defp rows(items, assigns) do
    Enum.map(Queue.rows(items), fn
      {id, group} -> group(id, group, assigns)
      item -> row(item, assigns)
    end)
  end

  defp row(item, assigns) do
    open? = item.id == assigns.open

    %{
      id: item.id,
      item: item,
      open?: open?,
      fresh?: item.id in assigns.fresh,
      upload: if(open?, do: invoice_upload(item, assigns))
    }
  end

  # The upload in the open row of a transfer without an invoice, for those who may add one.
  defp invoice_upload(%{invoice_for: id}, %{uploads: %{transfer_invoice: config}} = assigns) do
    sending? = Enum.any?(config.entries, &(&1.valid? and not &1.done?))

    %{
      input: "##{config.ref}",
      reading?: is_map_key(assigns.reading, id) or (sending? and assigns.adding_to == id),
      disabled?: sending?
    }
  end

  defp invoice_upload(_item, _assigns), do: nil

  defp group(id, [first | _] = items, assigns) do
    # The assistant answers for the whole group, not for the items a search left of it.
    asked = if assigns.assistant? and assigns.query == "", do: Queue.group_question(id)
    {note, items} = if asked, do: {asked.note, items}, else: shared_note(items)
    {shown, rest} = Enum.split(items, assigns.group_shown)

    %{
      id: id,
      count: length(items),
      names:
        items
        |> Enum.map(& &1.person)
        |> Enum.uniq()
        |> Enum.take(@group_names)
        |> Enum.join(", "),
      note: note,
      question: asked[:question],
      # Like the assistant, putting aside concerns all of them, not what a search left.
      put_aside:
        if(first.section == :earlier and assigns.query == "",
          do: Queue.earlier_item(length(items))
        ),
      rows: Enum.map(shown, &row(&1, assigns)),
      more: min(length(rest), @group_page),
      open?: id in [assigns.open, group_of(assigns.open, assigns.items)]
    }
  end

  # What every item of the group notes is said once, above them.
  defp shared_note([first | _] = items) do
    if Enum.all?(items, &(&1[:note] == first[:note])),
      do: {first[:note], Enum.map(items, &Map.delete(&1, :note))},
      else: {nil, items}
  end

  defp in_categories(items, chosen) do
    if MapSet.size(chosen) == 0, do: items, else: Enum.filter(items, &(&1.category in chosen))
  end

  defp matching(items, ""), do: items

  defp matching(items, query) do
    query = searched(query)

    Enum.filter(items, fn item ->
      [item.title, item.person, item.context, Map.get(item, :date_range), Map.get(item, :amount)]
      |> Enum.reject(&is_nil/1)
      |> Enum.any?(&(&1 |> searched() |> String.contains?(query)))
    end)
  end

  # Amounts are written with spaces that no keyboard has.
  defp searched(text), do: text |> String.downcase() |> String.replace(~r/\s/u, "")

  defp greeting(items) do
    case Queue.count(items) do
      0 -> gettext("All done")
      count -> ngettext("%{count} item", "%{count} items", count)
    end
  end
end
