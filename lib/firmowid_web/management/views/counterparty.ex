defmodule FirmowidWeb.Management.Views.Counterparty do
  @moduledoc """
  Management LiveView for displaying a counterparty and basic invoicing stats.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Ash.Notifier.Notification
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Calculations.CooperationValue
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatNumber
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Components.CounterpartyParties
  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias FirmowidWeb.Management.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :counterparties}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    # VatIdCheckWorker checks a saved number right away; show its result when it lands.
    if connected?(socket), do: Endpoint.subscribe("counterparty:vat_id_checked:#{id}")

    scope = socket.assigns.ash_scope

    # The sales invoicing role adds and edits counterparties but neither archives them nor
    # sees cost invoices or which invoices are paid, which the statistics and the filter tell.
    {:ok,
     assign(socket,
       can_archive?: Ash.can?({Counterparty, :archive}, scope),
       costs_visible?: Ash.can?({CostInvoice, :list}, scope),
       payments_visible?: Ash.can?({SalesInvoiceTransaction, :read}, scope),
       bank_connected?: Ash.load!(socket.assigns.current_org, :bank_connected?, scope: scope).bank_connected?
     )}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    scope = socket.assigns.ash_scope
    params = Navigation.counterparty_params(params)
    return_path = Navigation.counterparty_return_path(params)

    case Invoicing.get_counterparty(id, scope: scope, not_found_error?: false) do
      {:ok, nil} ->
        {:noreply, push_navigate(socket, to: return_path)}

      {:ok, counterparty} ->
        invoice_filter =
          Navigation.parse_counterparty_invoice_filter(params["filtr_faktur"]) || :all

        {:noreply,
         socket
         |> assign(:params, params)
         |> assign_counterparty_page(counterparty, invoice_filter)}

      {:error, _error} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Could not load the counterparty."))
         |> push_navigate(to: return_path)}
    end
  end

  @impl true
  def handle_event("archive_counterparty", _params, socket) do
    scope = socket.assigns.ash_scope

    case Invoicing.archive_counterparty(socket.assigns.counterparty, %{}, scope: scope) do
      {:ok, counterparty} ->
        {:noreply, assign_counterparty_page(socket, counterparty)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not archive the counterparty."))}
    end
  end

  def handle_event("unarchive_counterparty", _params, socket) do
    scope = socket.assigns.ash_scope

    case Invoicing.unarchive_counterparty(socket.assigns.counterparty, %{}, scope: scope) do
      {:ok, counterparty} ->
        {:noreply, assign_counterparty_page(socket, counterparty)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not restore the counterparty."))}
    end
  end

  def handle_event("delete_counterparty", _params, socket) do
    case Invoicing.destroy_counterparty(socket.assigns.counterparty,
           scope: socket.assigns.ash_scope
         ) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The counterparty was deleted."))
         |> push_navigate(to: Navigation.counterparty_return_path(socket.assigns.params))}

      # Something began to use it since the page was opened.
      {:error, _error} ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           gettext(
             "This counterparty is in use: by an invoice, a project, a third party or a merged duplicate. Archive it instead of deleting it."
           )
         )
         |> assign_counterparty_page(socket.assigns.counterparty)}
    end
  end

  def handle_event("copy_identifier", %{"value" => value}, socket) do
    {:noreply,
     socket
     |> push_event("copy-to-clipboard", %{text: value})
     |> LiveToast.put_toast(:success, gettext("Identifier copied."))}
  end

  def handle_event("increase_invoice_limit", _params, socket) do
    new_limit = socket.assigns.invoice_limit + invoice_limit()
    {:noreply, assign(socket, :invoice_limit, new_limit)}
  end

  @impl true
  def handle_info(
        %Broadcast{payload: %Notification{data: %{id: id} = checked}},
        %{assigns: %{counterparty: %{id: id}}} = socket
      ) do
    counterparty = %{
      socket.assigns.counterparty
      | vat_id_status: checked.vat_id_status,
        vat_id_checked_at: checked.vat_id_checked_at,
        nip_registers: checked.nip_registers
    }

    {:noreply,
     socket
     |> assign(:counterparty, counterparty)
     |> assign(:vat_id, vat_id_status(counterparty))}
  end

  def handle_info(%Broadcast{}, socket), do: {:noreply, socket}

  # A counterparty with third parties cannot be deleted, so the button comes and goes with them.
  def handle_info(:third_parties_changed, socket) do
    %{counterparty: counterparty, can_archive?: can_archive?, ash_scope: scope} = socket.assigns
    load = if can_archive?, do: [:used?], else: []

    {:noreply, assign(socket, :counterparty, Ash.load!(counterparty, load, scope: scope))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto my-4 flex w-full max-w-screen-2xl flex-col gap-x-10 gap-y-5 xl:grid xl:grid-cols-[96px_minmax(0,1fr)_96px] xl:grid-rows-[repeat(5,max-content)]">
      <.back
        navigate={Navigation.counterparty_return_path(@params)}
        class="col-start-1 row-start-1 self-start xl:self-center"
      />

      <.page_header
        counterparty={@counterparty}
        params={@params}
        can_archive?={@can_archive?}
        class="col-start-2 row-start-1"
      />
      <.delete_modal :if={deletable?(@counterparty, @can_archive?)} counterparty={@counterparty} />

      <.duplicate_notice
        :if={@duplicates != []}
        counterparty={@counterparty}
        duplicate={hd(@duplicates)}
        params={@params}
        class="col-start-2 mt-3"
      />

      <.archive_notice
        :if={@counterparty.archived_at}
        counterparty={@counterparty}
        can_archive?={@can_archive?}
        class="col-start-2 row-start-2 mt-3"
      />

      <.details_and_stats
        counterparty={@counterparty}
        scope={@ash_scope}
        vat_id={@vat_id}
        params={@params}
        stats={@stats}
        class={[
          "col-start-2",
          if(@counterparty.archived_at, do: "mt-5", else: "mt-3")
        ]}
      />

      <.invoices_section
        counterparty={@counterparty}
        params={@params}
        invoice_filter={@invoice_filter}
        invoices={@invoices}
        limit={@invoice_limit}
        payments_visible?={@payments_visible?}
        bank_connected?={@bank_connected?}
        class="col-start-2"
      />
    </div>
    """
  end

  attr :counterparty, :map, required: true
  attr :params, :map, default: %{}
  attr :can_archive?, :boolean, required: true
  attr :class, :any, default: nil

  defp page_header(assigns) do
    ~H"""
    <div class={["flex min-h-12 flex-wrap items-center justify-between gap-4", @class]}>
      <h1 class="flex min-w-0 flex-wrap items-center gap-4 role-subpage-title wrap-anywhere">
        {@counterparty.display_label}
        <.badge :if={@counterparty.archived_at} class="text-grey-700!">
          <Lucideicons.archive class="size-4" /> {gettext("archived")}
        </.badge>
      </h1>

      <%!-- TODO(design-review): provisional: up to four buttons in a row, which wrap on a phone.
           Alternative: merging, archiving and deleting in a menu beside "Edit". --%>
      <div class="flex flex-wrap gap-4 max-sm:gap-2">
        <%= if @can_archive? and !@counterparty.archived_at do %>
          <.link
            navigate={Navigation.counterparty_merge_path(@counterparty.id, @params)}
            kind="button"
            variant="outline"
          >
            <Lucideicons.merge /> {pgettext("counterparty action", "Merge")}
          </.link>
          <.button variant="outline" type="button" phx-click="archive_counterparty">
            <.icon name="hero-archive-box-mini" class="size-5" /> {pgettext(
              "archive action",
              "Archive"
            )}
          </.button>
        <% end %>
        <.button
          :if={deletable?(@counterparty, @can_archive?)}
          variant="outline"
          type="button"
          phx-click={show_modal("delete-counterparty-modal")}
        >
          <Lucideicons.trash_2 /> {gettext("Delete")}
        </.button>

        <.link
          :if={!@counterparty.merged_into_id}
          navigate={Navigation.counterparty_edit_path(@counterparty.id, @params)}
          kind="button"
          variant="outline"
        >
          <Lucideicons.square_pen /> {gettext("Edit")}
        </.link>
      </div>
    </div>
    """
  end

  defp deletable?(counterparty, can_archive?), do: can_archive? and !counterparty.used? and !counterparty.merged_into_id

  attr :counterparty, :map, required: true

  defp delete_modal(assigns) do
    ~H"""
    <.modal
      id="delete-counterparty-modal"
      size="large"
      on_cancel={hide_modal("delete-counterparty-modal")}
    >
      <:header>
        <.modal_heading
          id="delete-counterparty-modal"
          title={gettext("Delete %{name}?", name: @counterparty.display_label)}
        >
          {gettext("The counterparty has no invoices or projects. Its data is deleted for good.")}
        </.modal_heading>
      </:header>
      <.modal_footer class="mt-0">
        <.button
          type="button"
          variant="outline"
          size="small"
          phx-click={JS.exec("data-cancel", to: "#delete-counterparty-modal")}
        >
          {gettext("Cancel")}
        </.button>
        <.button
          type="button"
          variant="destructive"
          size="small"
          phx-click="delete_counterparty"
          phx-disable-with={gettext("Deleting...")}
        >
          {gettext("Delete counterparty")}
        </.button>
      </.modal_footer>
    </.modal>
    """
  end

  attr :counterparty, :map, required: true
  attr :duplicate, :map, required: true
  attr :params, :map, required: true
  attr :class, :any, default: nil

  defp duplicate_notice(assigns) do
    ~H"""
    <.alert
      id="counterparty-duplicate"
      class={@class}
      title={gettext("This may be the same client saved twice")}
    >
      {gettext("%{name} has the same or a similar name.",
        name: CounterpartyHelpers.identified_label(@duplicate)
      )}
      <:actions>
        <.link
          kind="button"
          variant="outline"
          size="small"
          navigate={
            Navigation.counterparty_merge_path(
              @counterparty.id,
              Map.put(@params, "duplikat", @duplicate.id)
            )
          }
        >
          {gettext("Compare and merge")}
        </.link>
      </:actions>
    </.alert>
    """
  end

  attr :counterparty, :map, required: true
  attr :can_archive?, :boolean, required: true
  attr :class, :any, default: nil

  defp archive_notice(%{counterparty: %{merged_into_id: merged_into_id}} = assigns) when merged_into_id != nil do
    ~H"""
    <div class={["flex items-center gap-4 rounded-lg bg-grey-200 p-4 text-grey-700", @class]}>
      <Lucideicons.info class="size-4 shrink-0" />
      <p class="role-body text-balance">
        {gettext(
          "This counterparty was merged on %{date}. Its invoices, projects and numbers are now here:",
          date: Firmowid.Cldr.Date.to_string!(@counterparty.archived_at, format: :long)
        )}
        <.link
          navigate={Navigation.counterparty_path(@counterparty.merged_into_id)}
          kind="unstyled"
          class="font-medium text-grey-900 underline"
        >
          {@counterparty.merged_into.display_label}
        </.link>
      </p>
    </div>
    """
  end

  defp archive_notice(assigns) do
    ~H"""
    <div class={[
      "flex items-center gap-4 rounded-lg bg-grey-200 p-4 text-grey-700",
      @class
    ]}>
      <Lucideicons.info class="size-4" />
      <p class="role-body text-balance">
        {gettext(
          "The counterparty was archived on %{date}. The data remains available historically, but the counterparty will not appear in new selections.",
          date: Firmowid.Cldr.Date.to_string!(@counterparty.archived_at, format: :long)
        )}
      </p>

      <.button
        :if={@can_archive?}
        variant="secondary"
        size="small"
        type="button"
        phx-click="unarchive_counterparty"
        class="ml-auto"
      >
        {gettext("Restore counterparty")}
      </.button>
    </div>
    """
  end

  attr :counterparty, :map, required: true
  attr :scope, :map, required: true

  attr :vat_id, :map,
    required: true,
    doc: "EU VAT number or NIP status from `vat_id_status/1`, nil when not applicable"

  attr :params, :map, default: %{}

  attr :stats, :map,
    required: true,
    doc: "nil when the member does not see which invoices are paid"

  attr :class, :any, default: nil

  defp details_and_stats(assigns) do
    ~H"""
    <div class={[
      "grid items-start gap-5",
      (@stats || @vat_id) && "xl:grid-cols-[minmax(0,1.5fr)_minmax(0,0.95fr)]",
      @class
    ]}>
      <div class="space-y-5">
        <section class="rounded-lg bg-white p-6 shadow-card">
          <div class="grid gap-x-12 gap-y-6 sm:grid-cols-[minmax(0,265px)_minmax(0,322px)]">
            <div class="space-y-6">
              <div class="space-y-1">
                <p class="role-label">
                  {if @counterparty.type == :individual,
                    do: CountryCodes.personal_id_label(@counterparty.country),
                    else: "NIP / ID"}
                </p>
                <div class="flex items-center gap-2 role-body text-black">
                  <p>{CounterpartyHelpers.identifier(@counterparty)}</p>
                  <.button
                    :if={CounterpartyHelpers.identifier(@counterparty) != "—"}
                    type="button"
                    variant="icon"
                    phx-click="copy_identifier"
                    phx-value-value={CounterpartyHelpers.identifier(@counterparty)}
                    aria-label={gettext("Copy identifier")}
                    class="h-6 w-7 duration-300"
                  >
                    <.icon name="hero-document-duplicate" class="size-5" />
                  </.button>
                </div>
              </div>

              <div :if={@counterparty.internal_id} id="counterparty-internal-id" class="space-y-1">
                <p class="role-label">{gettext("Internal ID (IDWew)")}</p>
                <p class="role-body text-black">{@counterparty.internal_id}</p>
              </div>

              <div class="space-y-1">
                <p class="role-label">{gettext("Address")}</p>
                <p class="role-body whitespace-pre-line text-black" phx-no-format>{formatted_multiline(@counterparty.address)}</p>
              </div>

              <div class="space-y-1">
                <p class="role-label">{gettext("Country")}</p>
                <p class="role-body text-black">{country_label(@counterparty.country)}</p>
              </div>
            </div>

            <div class="space-y-6">
              <div class="space-y-1">
                <p class="role-label">{pgettext("counterparty", "Full name")}</p>
                <p class="role-body text-black">
                  {CounterpartyHelpers.full_name(@counterparty)}
                </p>
              </div>

              <div :if={@counterparty.krs} class="space-y-1">
                <p class="role-label">{gettext("KRS number")}</p>
                <p class="role-body text-black">{@counterparty.krs}</p>
              </div>

              <div :if={@counterparty.regon} class="space-y-1">
                <p class="role-label">REGON</p>
                <p class="role-body text-black">{@counterparty.regon}</p>
              </div>

              <div class="space-y-2">
                <p class="role-label">{gettext("Contact")}</p>
                <div class="space-y-2 role-body text-black">
                  <div class="flex items-center gap-2">
                    <.icon name="hero-envelope" class="size-4 shrink-0 text-grey-700" />
                    <span>{@counterparty.email || "—"}</span>
                  </div>
                  <div class="flex items-center gap-2">
                    <.icon name="hero-phone" class="size-4 shrink-0 text-grey-700" />
                    <span>{@counterparty.phone || "—"}</span>
                  </div>
                </div>
              </div>

              <div :if={@counterparty.is_different_mail_address} class="space-y-1">
                <p class="role-label">{gettext("Correspondence address")}</p>
                <p class="role-body whitespace-pre-line text-black" phx-no-format>{formatted_multiline(@counterparty.mail_address)}</p>
              </div>
            </div>
          </div>
        </section>

        <.live_component
          module={CounterpartyParties}
          id="counterparty-parties"
          counterparty={@counterparty}
          scope={@scope}
        />

        <section class="rounded-lg bg-white p-6 shadow-card">
          <p class="mb-2 role-label">{gettext("Notes")}</p>
          <p class="role-body whitespace-pre-line text-black" phx-no-format>{@counterparty.description || "—"}</p>
        </section>
      </div>

      <div :if={@stats || @vat_id} class="space-y-5">
        <.verification :if={@vat_id} counterparty={@counterparty} vat_id={@vat_id} params={@params} />
        <.statistics :if={@stats} stats={@stats} />
      </div>
    </div>
    """
  end

  attr :counterparty, :map, required: true
  attr :vat_id, :map, required: true, doc: "the status from `vat_id_status/1`"
  attr :params, :map, required: true

  # What the registers say about the number: the conclusion, then each register's answer.
  # TODO(design-review): provisional: a card of its own above the statistics (before: small
  # print under the NIP). Alternative: below the statistics.
  defp verification(assigns) do
    ~H"""
    <section
      id="counterparty-vat-id-status"
      data-result={@vat_id.result}
      class="space-y-4 rounded-lg bg-white p-6 shadow-card"
    >
      <h3 class="role-tile-title">{gettext("Verification")}</h3>
      <.badge tone={@vat_id.tone}>{@vat_id.badge}</.badge>

      <.alert :if={@vat_id.problem} id="counterparty-vat-id-alert" tone="danger">
        {@vat_id.problem}
        <:actions :if={@vat_id.fix?}>
          <.link
            kind="button"
            variant="outline"
            size="small"
            navigate={Navigation.counterparty_edit_path(@counterparty.id, @params)}
          >
            {gettext("Correct the number")}
          </.link>
        </:actions>
      </.alert>

      <dl
        :if={@vat_id.registers != []}
        id="counterparty-nip-registers"
        class="divide-y divide-grey-200 text-sm"
      >
        <div
          :for={{register, answer} <- @vat_id.registers}
          class="flex items-baseline justify-between gap-4 py-2"
        >
          <dt class="shrink-0 text-grey-700">{register}</dt>
          <dd class="text-right text-black">{answer}</dd>
        </div>
      </dl>
      <p :if={@vat_id.meta} class="text-xs role-secondary">{@vat_id.meta}</p>
    </section>
    """
  end

  attr :stats, :map, required: true

  defp statistics(assigns) do
    ~H"""
    <section class="rounded-lg bg-white p-6 shadow-card">
      <div class="space-y-6">
        <h3 class="role-tile-title">{gettext("Statistics")}</h3>

        <div :for={kind <- @stats.kinds} class="space-y-4">
          <p class="flex items-center gap-2 role-card-title">
            <span class={kind_dot_styles(kind.kind)} aria-hidden="true"></span>
            {kind_heading(kind.kind)}
          </p>

          <div class="space-y-1">
            <p class="role-label">{pgettext("invoice amount", "Paid")}</p>
            <p class={kind_total_styles(kind.kind)}>
              {money_to_string(kind.paid)}
            </p>
          </div>

          <div class="grid grid-cols-2 gap-5">
            <div class="space-y-1">
              <p class="role-label font-normal">{gettext("Number of invoices")}</p>
              <p class="role-body text-black">{kind.count}</p>
            </div>

            <div class="space-y-1">
              <p class="role-label font-normal">{gettext("Average invoice amount")}</p>
              <p class="role-amount text-black">{money_to_string(kind.average)}</p>
            </div>
          </div>
        </div>
      </div>

      <div class="mt-6 border-t border-grey-200 pt-4">
        <div class="flex items-center justify-between rounded-lg bg-grey-50 px-3 py-2">
          <div class="space-y-1">
            <p class="role-label">{gettext("Last invoice")}</p>
            <p class="role-body text-black">{format_date(@stats.last_invoice_date)}</p>
          </div>

          <.icon name="hero-document-text-solid" class="size-6 text-grey-700" />
        </div>
      </div>
    </section>
    """
  end

  # An EU VAT number's country format is checked live; VIES by VatIdCheckWorker,
  # whose result is stored on the counterparty. A number that breaks its country
  # format is never sent to VIES, so its VIES result is not shown. Archived
  # counterparties are not checked, so they show no status.
  defp vat_id_status(%{tax_id_type: :eu_vat, tax_id: tax_id, archived_at: nil} = counterparty)
       when tax_id not in [nil, ""] do
    case EuVatNumber.check(counterparty.country, tax_id) do
      {:ok, _number} -> vies_status(counterparty)
      {:error, rule, suggestions} -> format_status(rule, suggestions, counterparty.country)
    end
  end

  # A NIP passed its checksum on save; the registers' answer comes from VatIdCheckWorker.
  defp vat_id_status(%{tax_id_type: :nip, tax_id: tax_id, archived_at: nil} = counterparty) when tax_id not in [nil, ""],
    do: nip_status(counterparty)

  defp vat_id_status(_counterparty), do: nil

  defp nip_status(%{vat_id_status: :active} = counterparty),
    do: registry_status(counterparty, "success", pgettext("NIP status", "Active VAT payer"))

  defp nip_status(%{vat_id_status: :exempt} = counterparty),
    do: registry_status(counterparty, "success", pgettext("NIP status", "VAT-exempt"))

  defp nip_status(%{vat_id_status: :no_vat} = counterparty),
    do: registry_status(counterparty, "neutral", pgettext("NIP status", "Not a VAT payer"))

  defp nip_status(%{vat_id_status: :closed, nip_registers: %{krs: :struck_off}} = counterparty),
    do: %{
      registry_status(counterparty, "danger", pgettext("NIP status", "Struck off KRS"))
      | problem:
          gettext(
            "KRS shows this company as struck off. Before you issue the next invoice, confirm the details with the counterparty."
          )
    }

  defp nip_status(%{vat_id_status: :closed, nip_registers: %{gus: :closed}} = counterparty),
    do: %{
      registry_status(counterparty, "danger", pgettext("NIP status", "Business closed"))
      | problem:
          gettext(
            "The GUS REGON register shows this business as closed. Before you issue the next invoice, confirm the details with the counterparty."
          )
    }

  defp nip_status(%{vat_id_status: :closed} = counterparty),
    do: %{
      registry_status(counterparty, "danger", pgettext("NIP status", "Business closed"))
      | problem:
          gettext(
            "CEIDG shows this business as deregistered. Before you issue the next invoice, confirm the details with the counterparty."
          )
    }

  # No register lists it, GUS included, which knows every business; a register can
  # still miss a fresh entry, so it is no proof the counterparty does not exist.
  defp nip_status(%{vat_id_status: :unconfirmed} = counterparty),
    do: registry_status(counterparty, "neutral", pgettext("NIP status", "Not confirmed in registers"))

  # Not checked yet: the check queued on save is running, or a register did not
  # answer and the next morning run tries again.
  defp nip_status(_counterparty),
    do: %{
      result: :pending,
      tone: "neutral",
      badge: pgettext("NIP status", "Checking in registers"),
      registers: [],
      meta: nil,
      problem: nil,
      fix?: false
    }

  defp registry_status(counterparty, tone, badge),
    do: %{
      result: counterparty.vat_id_status,
      tone: tone,
      badge: badge,
      registers: registers(counterparty.nip_registers),
      meta: checked_on(counterparty.vat_id_checked_at),
      problem: nil,
      fix?: false
    }

  # Each register's own answer, so the badge's conclusion can be traced to its source.
  # KRS, CEIDG and GUS are listed when the white list does not confirm a VAT payer.
  defp registers(nil), do: []

  defp registers(registers) do
    Enum.filter(
      [
        {gettext("VAT white list"), white_list_answer(registers.white_list)},
        registers.white_list in [:not_registered, :absent] && {"KRS", krs_answer(registers)},
        registers.ceidg && {"CEIDG", ceidg_answer(registers.ceidg)},
        registers.gus && {"REGON", gus_answer(registers.gus)}
      ],
      & &1
    )
  end

  defp white_list_answer(:active), do: pgettext("NIP status", "Active VAT payer")
  defp white_list_answer(:exempt), do: pgettext("NIP status", "VAT-exempt")

  defp white_list_answer(:not_registered), do: pgettext("VAT white list", "Listed as not registered for VAT")

  defp white_list_answer(:absent), do: pgettext("register", "Not listed")
  defp white_list_answer(:invalid), do: pgettext("VAT white list", "Rejects the NIP as invalid")

  defp krs_answer(%{krs: :entered, krs_number: number}),
    do: pgettext("KRS", "Entered under number %{number}", number: number)

  defp krs_answer(%{krs: :struck_off, krs_number: number}),
    do: pgettext("KRS", "Number %{number} struck off", number: number)

  defp krs_answer(%{krs: :not_found, krs_number: number}),
    do: pgettext("KRS", "No entry under number %{number}", number: number)

  defp krs_answer(%{krs: :other_nip, krs_number: number}),
    do: pgettext("KRS", "Number %{number} belongs to another NIP", number: number)

  defp krs_answer(%{white_list: :not_registered}), do: pgettext("KRS", "No number in the VAT white list")

  defp krs_answer(%{white_list: :absent}), do: pgettext("KRS", "Add the KRS number to check")

  defp ceidg_answer(:listed), do: pgettext("CEIDG", "Business not deregistered")
  defp ceidg_answer(:deregistered), do: pgettext("CEIDG", "Business deregistered")
  defp ceidg_answer(:absent), do: pgettext("register", "Not listed")

  defp gus_answer(:operating), do: pgettext("REGON", "Business operating")
  defp gus_answer(:closed), do: pgettext("REGON", "Business closed")
  defp gus_answer(:absent), do: pgettext("register", "Not listed")

  defp vies_status(%{vat_id_status: :active, vat_id_checked_at: checked_at}),
    do: %{
      result: :active,
      tone: "success",
      badge: pgettext("EU VAT status", "Active in VIES"),
      registers: [],
      meta: checked_on(checked_at),
      problem: nil,
      fix?: false
    }

  defp vies_status(%{vat_id_status: :inactive, vat_id_checked_at: checked_at}),
    do: %{
      result: :inactive,
      tone: "danger",
      badge: pgettext("EU VAT status", "Inactive in VIES"),
      registers: [],
      meta: checked_on(checked_at),
      problem: gettext("Before you issue the next invoice, ask the counterparty for a current EU VAT number."),
      fix?: false
    }

  # Not checked yet: the check queued on save is running, or VIES did not answer
  # and the next morning run tries again.
  defp vies_status(_counterparty),
    do: %{
      result: :pending,
      tone: "neutral",
      badge: pgettext("EU VAT status", "Checking in VIES"),
      registers: [],
      meta: nil,
      problem: nil,
      fix?: false
    }

  defp format_status(rule, suggestions, country),
    do: %{
      result: rule,
      tone: "danger",
      badge:
        if(rule == :checksum,
          do: pgettext("EU VAT status", "Wrong number"),
          else: pgettext("EU VAT status", "Wrong format")
        ),
      registers: [],
      meta: nil,
      problem: format_problem(rule, suggestions, country),
      fix?: true
    }

  defp format_problem(:checksum, _suggestions, _country),
    do:
      gettext(
        "The check digit does not match, probably because of a typo. We will check the number in VIES once it is corrected."
      )

  defp format_problem(:format, [{:number, number} | _rest], _country),
    do:
      gettext(
        "The number does not match this country's pattern. Did you mean %{number}? We will check it in VIES once it is corrected.",
        number: number
      )

  defp format_problem(:format, [{:country, other, _number} | _rest], _country),
    do:
      gettext(
        "The number matches the pattern for %{country}, not the counterparty's country. Check that the country is right.",
        country: CountryCodes.country_name(other)
      )

  defp format_problem(:format, [], country),
    do:
      gettext(
        "The number does not match this country's pattern: %{pattern}, where 9 is a digit and X a letter. We will check it in VIES once it is corrected.",
        pattern: EuVatNumber.pattern(country)
      )

  defp checked_on(checked_at), do: gettext("Checked on %{date}", date: format_date(checked_at))

  attr :counterparty, :map, required: true
  attr :params, :map, default: %{}
  attr :invoice_filter, :atom, required: true
  attr :invoices, :list, required: true
  attr :class, :any, default: nil
  attr :limit, :integer
  attr :payments_visible?, :boolean, required: true

  attr :bank_connected?, :boolean,
    required: true,
    doc: "without a bank a skipped invoice was marked as paid by hand, and its status says so"

  defp invoices_section(assigns) do
    ~H"""
    <section class={[
      "flex flex-col rounded-lg bg-white p-6",
      @class
    ]}>
      <div class="mb-4 flex items-center justify-between gap-4">
        <h3 class="role-tile-title">{gettext("Invoices")}</h3>

        <.filter_pills :if={@payments_visible?} label={nil} class="max-md:w-auto">
          <:pill
            :for={
              {value, label} <- [
                {:all, pgettext("counterparty invoice filter", "All")},
                {:unpaid, pgettext("counterparty invoice filter", "Unpaid")},
                {:paid, pgettext("counterparty invoice filter", "Paid")}
              ]
            }
            patch={
              Navigation.counterparty_path(@counterparty.id, %{
                filtr_faktur: Navigation.encode_counterparty_invoice_filter(value),
                powrot_do: @params["powrot_do"]
              })
            }
            active={@invoice_filter == value}
          >
            {label}
          </:pill>
        </.filter_pills>
      </div>

      <%= if @invoices == [] do %>
        <div class="py-6 text-center text-sm role-secondary">
          {gettext("No invoices for the selected filter.")}
        </div>
      <% else %>
        <div class={[
          "grid gap-x-6 gap-y-2 max-md:grid-cols-1",
          cond do
            not @payments_visible? ->
              "grid-cols-[220px_min-content_1fr_140px_min-content]"

            @bank_connected? ->
              "grid-cols-[220px_min-content_1fr_140px_minmax(123px,max-content)_min-content]"

            true ->
              "grid-cols-[200px_min-content_1fr_120px_max-content_min-content]"
          end
        ]}>
          <div class="col-span-full grid grid-cols-subgrid px-2 py-1 role-table-header max-md:hidden">
            <p>{gettext("Invoice number")}</p>
            <p><span class="sr-only">{gettext("Type")}</span></p>
            <p class="text-left">{gettext("Issue date")}</p>
            <p class="text-right">{gettext("Amount")}</p>
            <p :if={@payments_visible?}>{gettext("Status")}</p>
          </div>

          <div class="col-span-full grid grid-cols-subgrid gap-y-2">
            <div
              :for={invoice <- Enum.take(@invoices, @limit)}
              :key={invoice.id}
              class="col-span-full grid grid-cols-subgrid items-center rounded-sm bg-grey-50 px-2 py-3 max-md:flex max-md:flex-wrap max-md:gap-x-2 max-md:gap-y-1"
            >
              <.link
                kind="unstyled"
                navigate={
                  invoice_path(invoice, Navigation.counterparty_path(@counterparty.id, @params))
                }
                class="hover:underline max-md:min-w-0 max-md:flex-1 max-md:wrap-anywhere"
              >
                {invoice.number}
              </.link>
              <.badge class={["justify-self-start max-md:order-2", kind_chip_styles(invoice.kind)]}>
                {kind_label(invoice.kind)}
              </.badge>
              <p class="text-left max-md:order-2">{format_date(invoice.issue_date)}</p>
              <p class="text-right max-md:ml-auto">{money_to_string(invoice.amount)}</p>
              <%!-- On phones the number and amount make the first line; this starts the second. --%>
              <span class="order-1 basis-full md:hidden" aria-hidden="true"></span>
              <div
                :if={@payments_visible?}
                class="flex max-md:order-2 max-md:ml-auto"
              >
                <.invoice_status_badge invoice={invoice} bank_connected?={@bank_connected?} />
              </div>
              <.link
                kind="unstyled"
                navigate={
                  invoice_path(invoice, Navigation.counterparty_path(@counterparty.id, @params))
                }
                class="text-grey-500 hover:text-grey-700 max-md:hidden"
                aria-label={gettext("Open invoice %{number}", number: invoice.number)}
              >
                <Lucideicons.chevron_right class="size-4" />
              </.link>
            </div>
          </div>
        </div>
        <.button
          :if={length(@invoices) > @limit}
          variant="ghost"
          size="small"
          phx-click="increase_invoice_limit"
          class="mt-4 self-center"
        >
          {gettext("Load more invoices")}
        </.button>
      <% end %>
    </section>
    """
  end

  defp assign_counterparty_page(socket, counterparty, invoice_filter \\ nil) do
    scope = socket.assigns.ash_scope
    payments_visible? = socket.assigns.payments_visible?
    invoice_limit = socket.assigns[:invoice_limit] || invoice_limit()

    invoice_filter =
      if payments_visible?,
        do: invoice_filter || socket.assigns[:invoice_filter] || :all,
        else: :all

    counterparty =
      Ash.load!(
        counterparty,
        [:display_label, :tax_id_type, merged_into: [:display_label]] ++
          if(socket.assigns.can_archive?, do: [:used?], else: []) ++
          if(payments_visible?, do: [:cooperation_value], else: []),
        scope: scope
      )

    sales_invoices = list_sales_invoices(counterparty.id, payments_visible?, scope)

    cost_invoices =
      if socket.assigns.costs_visible?, do: list_cost_invoices(counterparty.id, scope), else: []

    invoices = invoice_rows(sales_invoices, cost_invoices)

    socket
    |> assign(:counterparty, counterparty)
    |> assign(:duplicates, duplicates(counterparty, socket.assigns))
    |> assign(:vat_id, vat_id_status(counterparty))
    |> assign(:invoice_filter, invoice_filter)
    |> assign(
      :stats,
      if(payments_visible?, do: build_stats(counterparty, sales_invoices, cost_invoices))
    )
    |> assign(
      :invoices,
      filter_invoices(invoices, invoice_filter, socket.assigns.bank_connected?)
    )
    |> assign(:page_title, counterparty.display_label)
    |> assign(:invoice_limit, invoice_limit)
  end

  # Only who may merge them is told.
  defp duplicates(%{archived_at: nil} = counterparty, %{can_archive?: true, ash_scope: scope}) do
    counterparties =
      Invoicing.list_counterparties!(%{status: :active}, load: [:display_label], scope: scope)

    CounterpartyDetection.duplicates_among(counterparty, counterparties)
  end

  defp duplicates(_counterparty, _assigns), do: []

  defp list_sales_invoices(counterparty_id, payments_visible?, scope) do
    Invoicing.list_sales_invoices!(%{submission: :confirmed},
      scope: scope,
      query: [filter: [effective_counterparty_id: counterparty_id]],
      load:
        [:effective_amount] ++
          if(payments_visible?, do: [:reconciliation_status, :is_settled_by_advances], else: [])
    )
  end

  # Linked corrections are folded into their original's effective amount.
  defp list_cost_invoices(counterparty_id, scope) do
    Invoicing.list_cost_invoices!(%{merge_corrections: true},
      scope: scope,
      query: [filter: [counterparty_id: counterparty_id]],
      load: [:effective_amount, :effective_sale_date, :reconciliation_status]
    )
  end

  defp invoice_rows(sales_invoices, cost_invoices) do
    sales =
      for invoice <- sales_invoices,
          do: %{
            id: invoice.id,
            kind: :sales,
            number: invoice.invoice_number,
            issue_date: invoice.issue_date,
            amount: invoice.effective_amount,
            # Not loaded for the sales invoicing role, which does not see payments.
            reconciliation_status: invoice.reconciliation_status
          }

    costs =
      for invoice <- cost_invoices,
          do: %{
            id: invoice.id,
            kind: :cost,
            number: invoice.invoice_identifier || gettext("Cost invoice"),
            issue_date: invoice.issue_date,
            amount: invoice.effective_amount,
            reconciliation_status: invoice.reconciliation_status
          }

    Enum.sort(sales ++ costs, &newer?/2)
  end

  # A cost invoice read from a document may have no issue date; it goes last.
  defp newer?(%{issue_date: nil}, _other), do: false
  defp newer?(_invoice, %{issue_date: nil}), do: true
  defp newer?(invoice, other), do: Date.compare(invoice.issue_date, other.issue_date) != :lt

  defp filter_invoices(invoices, :all, _bank_connected?), do: invoices

  defp filter_invoices(invoices, :unpaid, _bank_connected?),
    do: Enum.filter(invoices, &(&1.reconciliation_status == :pending))

  defp filter_invoices(invoices, :paid, true), do: Enum.filter(invoices, &(&1.reconciliation_status == :matched))

  # Without a bank a skipped invoice reads as paid, so it belongs with the paid ones.
  defp filter_invoices(invoices, :paid, false),
    do: Enum.filter(invoices, &(&1.reconciliation_status in [:matched, :skipped]))

  defp invoice_path(%{kind: :sales, id: id}, return_to), do: InvoicingNavigation.sales_invoice_show_path(id, return_to)

  defp invoice_path(%{kind: :cost, id: id}, return_to), do: InvoicingNavigation.cost_invoice_show_path(id, return_to)

  # One block per kind the counterparty has invoices of; sales when it has none.
  defp build_stats(counterparty, sales_invoices, cost_invoices) do
    paid_sales = Enum.filter(sales_invoices, &(&1.reconciliation_status == :matched))
    paid_costs = Enum.filter(cost_invoices, &(&1.reconciliation_status == :matched))

    cost_total =
      paid_costs
      |> Enum.map(
        &%{
          effective_amount: &1.effective_amount,
          sale_date: conversion_date(&1)
        }
      )
      |> CooperationValue.total()
      |> negate()

    # The cooperation value counts the advances instead of an invoice they settled.
    sales =
      kind_stats(
        :sales,
        counterparty.cooperation_value,
        length(sales_invoices),
        Enum.count(paid_sales, &(not &1.is_settled_by_advances))
      )

    costs = kind_stats(:cost, cost_total, length(cost_invoices), length(paid_costs))

    %{
      kinds:
        cond do
          cost_invoices == [] -> [sales]
          sales_invoices == [] -> [costs]
          true -> [sales, costs]
        end,
      last_invoice_date:
        (paid_sales ++ paid_costs)
        |> Enum.map(& &1.issue_date)
        |> Enum.reject(&is_nil/1)
        |> Enum.max(Date, fn -> nil end)
    }
  end

  # A cost invoice read from a document may have neither date; its rate is then the day it was added.
  defp conversion_date(invoice),
    do: invoice.effective_sale_date || invoice.issue_date || DateTime.to_date(invoice.inserted_at)

  # The average is over paid invoices, like the paid total.
  defp kind_stats(kind, nil, count, _paid_count), do: %{kind: kind, paid: nil, count: count, average: nil}

  defp kind_stats(kind, %{total: total, currency: currency}, count, paid_count) do
    paid = Money.new!(currency, total)

    %{
      kind: kind,
      paid: paid,
      count: count,
      average: if(paid_count > 0, do: Money.div!(paid, paid_count))
    }
  end

  # Costs are stored negative.
  defp negate(nil), do: nil
  defp negate(%{total: total} = paid), do: %{paid | total: Decimal.negate(total)}

  defp kind_heading(:sales), do: gettext("Sales")
  defp kind_heading(:cost), do: gettext("Costs")

  defp kind_label(:sales), do: pgettext("invoice side filter", "Sales")
  defp kind_label(:cost), do: pgettext("invoice side filter", "Cost")

  defp kind_dot_styles(:sales), do: "size-2 rounded-full bg-teal-700"
  defp kind_dot_styles(:cost), do: "size-2 rounded-full bg-rust-700"

  defp kind_total_styles(:sales), do: "text-xl font-medium text-teal-700"
  defp kind_total_styles(:cost), do: "text-xl font-medium text-rust-700"

  defp kind_chip_styles(:sales), do: "bg-teal-100! text-teal-700!"

  defp kind_chip_styles(:cost), do: "bg-rust-100! text-rust-700!"

  defp invoice_status(:skipped, false = _bank_connected?, true = _refund?),
    do: {pgettext("invoice payment status", "refund settled"), "bg-teal-100! text-teal-700!"}

  defp invoice_status(:skipped, false, false),
    do: {pgettext("invoice payment status", "paid outside the bank"), "bg-teal-100! text-teal-700!"}

  defp invoice_status(:pending, _bank_connected?, true),
    do: {pgettext("invoice payment status", "expected refund"), "bg-grey-200! text-grey-700!"}

  defp invoice_status(status, _bank_connected?, _refund?), do: invoice_status(status)

  defp invoice_status(:pending), do: {pgettext("invoice payment status", "unpaid"), "bg-rust-100! text-rust-700!"}

  defp invoice_status(:skipped), do: {pgettext("invoice payment status", "skipped"), "bg-grey-200! text-grey-700!"}

  defp invoice_status(:matched), do: {pgettext("invoice payment status", "paid"), "bg-teal-100! text-teal-700!"}

  # The seller refunds a cost invoice with a positive amount: mostly a correction.
  defp refund?(%{kind: :cost, amount: amount}), do: Money.positive?(amount)
  defp refund?(%{kind: :sales}), do: false

  defp money_to_string(nil), do: "—"
  defp money_to_string(%Money{} = amount), do: Money.to_string!(amount)

  defp format_date(nil), do: "—"
  defp format_date(date), do: Calendar.strftime(date, "%d.%m.%Y")

  # The country is required, so every saved counterparty has one.
  defp country_label(code), do: "#{CountryCodes.flag(code)} #{CountryCodes.country_name(code)}"

  defp formatted_multiline(nil), do: "—"
  defp formatted_multiline(""), do: "—"

  defp formatted_multiline(value) when is_binary(value) do
    value
    |> String.trim()
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n")
    |> case do
      "" -> "—"
      formatted -> formatted
    end
  end

  defp invoice_limit, do: 6

  attr :invoice, :map, required: true
  attr :bank_connected?, :boolean, required: true

  def invoice_status_badge(assigns) do
    {label, class_name} =
      invoice_status(
        assigns.invoice.reconciliation_status,
        assigns.bank_connected?,
        refund?(assigns.invoice)
      )

    assigns = assign(assigns, :label, label)
    assigns = assign(assigns, :class_name, class_name)

    ~H"""
    <.badge class={@class_name}>
      {@label}
    </.badge>
    """
  end
end
