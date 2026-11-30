defmodule FirmowidWeb.Management.Views.Counterparty do
  @moduledoc """
  Management LiveView for displaying a counterparty and basic invoicing stats.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Ash.Notifier.Notification
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatNumber
  alias Firmowid.Invoicing.Services.CounterpartyInvoiceSuggestions
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias FirmowidWeb.Management.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    # VatIdCheckWorker checks a saved number right away; show its result when it lands.
    if connected?(socket), do: Endpoint.subscribe("counterparty:vat_id_checked:#{id}")

    {:ok, socket}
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
         |> put_flash(:error, gettext("Could not load the counterparty"))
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
        {:noreply, put_flash(socket, :error, gettext("Could not archive the counterparty"))}
    end
  end

  def handle_event("unarchive_counterparty", _params, socket) do
    scope = socket.assigns.ash_scope

    case Invoicing.unarchive_counterparty(socket.assigns.counterparty, %{}, scope: scope) do
      {:ok, counterparty} ->
        {:noreply, assign_counterparty_page(socket, counterparty)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not restore the counterparty"))}
    end
  end

  def handle_event("copy_identifier", %{"value" => value}, socket) do
    {:noreply,
     socket
     |> push_event("copy-to-clipboard", %{text: value})
     |> LiveToast.put_toast(:success, gettext("Identifier copied"))}
  end

  def handle_event("connect_suggested_invoice", %{"invoice_id" => invoice_id}, socket) do
    scope = socket.assigns.ash_scope
    counterparty = socket.assigns.counterparty

    with {:ok, invoice} when not is_nil(invoice) <-
           Invoicing.get_sales_invoice(invoice_id, scope: scope),
         {:ok, _updated_invoice} <-
           Invoicing.attach_suggested_sales_invoice_counterparty(invoice, counterparty.id, scope: scope) do
      {:noreply,
       socket
       |> assign_counterparty_page(counterparty)
       |> LiveToast.put_toast(
         :success,
         gettext("The invoice has been linked to the counterparty")
       )}
    else
      {:ok, nil} ->
        {:noreply, put_flash(socket, :error, gettext("Invoice not found"))}

      {:error, %Ash.Error.Invalid{errors: [%{message: message} = error | _rest]}} ->
        {:noreply, put_flash(socket, :error, Inputs.translate_error({message, Map.get(error, :vars, [])}))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link the invoice to the counterparty"))}
    end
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

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto my-4 grid w-full max-w-screen-2xl grid-cols-[96px_minmax(0,1fr)_96px] grid-rows-[repeat(5,max-content)] gap-x-10 gap-y-5">
      <.back
        navigate={Navigation.counterparty_return_path(@params)}
        class="col-start-1 row-start-1 self-center"
      />

      <.page_header counterparty={@counterparty} params={@params} class="col-start-2 row-start-1" />

      <.archive_notice
        :if={@counterparty.archived_at}
        counterparty={@counterparty}
        class="col-start-2 row-start-2 mt-3"
      />

      <.details_and_stats
        counterparty={@counterparty}
        vat_id={@vat_id}
        params={@params}
        stats={@stats}
        class={[
          "col-start-2",
          if(@counterparty.archived_at, do: "mt-5", else: "mt-3")
        ]}
      />

      <.suggested_invoices_section
        :if={@suggested_invoices != []}
        counterparty={@counterparty}
        suggested_invoices={@suggested_invoices}
        params={@params}
        class="col-start-2"
      />

      <.invoices_section
        counterparty={@counterparty}
        params={@params}
        invoice_filter={@invoice_filter}
        invoices={@invoices}
        limit={@invoice_limit}
        class="col-start-2"
      />
    </div>
    """
  end

  attr :counterparty, :map, required: true
  attr :params, :map, default: %{}
  attr :class, :any, default: nil

  defp page_header(assigns) do
    ~H"""
    <div class={["flex min-h-12 items-center justify-between gap-4", @class]}>
      <p class="flex items-center gap-4 text-2xl/tight font-medium">
        {@counterparty.display_label}
        <span
          :if={@counterparty.archived_at}
          class="inline-flex items-center gap-2 rounded-full bg-grey-200 px-4 py-2 text-sm/snug font-normal text-grey-700"
        >
          <Lucideicons.archive class="size-4" /> {gettext("archived")}
        </span>
      </p>

      <div class="flex gap-4">
        <%= if !@counterparty.archived_at do %>
          <.button variant="outline" type="button" phx-click="archive_counterparty">
            <.icon name="hero-archive-box-mini" class="size-5" /> {pgettext(
              "archive action",
              "Archive"
            )}
          </.button>
        <% end %>

        <.link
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

  attr :counterparty, :map, required: true
  attr :class, :any, default: nil

  defp archive_notice(assigns) do
    ~H"""
    <div class={[
      "flex items-center gap-4 rounded-lg bg-grey-200 p-4 text-grey-700 shadow-card",
      @class
    ]}>
      <Lucideicons.info class="size-4" />
      <p class="text-sm/snug text-balance">
        {gettext(
          "The counterparty was archived on %{date}. The data remains available historically, but the counterparty will not appear in new selections.",
          date: Firmowid.Cldr.Date.to_string!(@counterparty.archived_at, format: :long)
        )}
      </p>

      <.button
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

  attr :vat_id, :map,
    required: true,
    doc: "EU VAT number or NIP status from `vat_id_status/1`, nil when not applicable"

  attr :params, :map, default: %{}
  attr :stats, :map, required: true
  attr :class, :any, default: nil

  defp details_and_stats(assigns) do
    ~H"""
    <div class={["grid grid-cols-[1.5fr_0.95fr] gap-5", @class]}>
      <div class="space-y-5">
        <section class="rounded-lg bg-white p-6 shadow-card">
          <div class="grid grid-cols-[minmax(0,265px)_minmax(0,322px)] gap-x-12 gap-y-6">
            <div class="space-y-6">
              <div class="space-y-1">
                <p class="text-sm/snug text-grey-700">
                  {if @counterparty.type == :individual, do: "PESEL", else: "NIP / ID"}
                </p>
                <div class="flex items-center gap-2 text-base/snug text-black">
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
                <div
                  :if={@vat_id}
                  id="counterparty-vat-id-status"
                  data-result={@vat_id.result}
                  class="mbs-2 flex flex-col items-start gap-1"
                >
                  <.badge tone={@vat_id.tone}>{@vat_id.badge}</.badge>
                  <dl
                    :if={@vat_id.registers != []}
                    id="counterparty-nip-registers"
                    class="text-xs/snug text-grey-600"
                  >
                    <div :for={{register, answer} <- @vat_id.registers}>
                      <dt class="inline">{register}:</dt>
                      <dd class="inline">{answer}</dd>
                    </div>
                  </dl>
                  <p :if={@vat_id.meta} class="text-xs/snug text-grey-600">{@vat_id.meta}</p>
                </div>
              </div>

              <div class="space-y-1">
                <p class="text-sm/snug text-grey-700">{gettext("Address")}</p>
                <p class="text-base/snug whitespace-pre-line text-black" phx-no-format>{formatted_multiline(@counterparty.address)}</p>
              </div>

              <div class="space-y-1">
                <p class="text-sm/snug text-grey-700">{gettext("Country")}</p>
                <p class="text-base/snug text-black">{country_label(@counterparty.country)}</p>
              </div>
            </div>

            <div class="space-y-6">
              <div class="space-y-1">
                <p class="text-sm/snug text-grey-700">{pgettext("counterparty", "Full name")}</p>
                <p class="text-base/snug text-black">
                  {CounterpartyHelpers.full_name(@counterparty)}
                </p>
              </div>

              <div :if={@counterparty.krs} class="space-y-1">
                <p class="text-sm/snug text-grey-700">{gettext("KRS number")}</p>
                <p class="text-base/snug text-black">{@counterparty.krs}</p>
              </div>

              <div :if={@counterparty.regon} class="space-y-1">
                <p class="text-sm/snug text-grey-700">REGON</p>
                <p class="text-base/snug text-black">{@counterparty.regon}</p>
              </div>

              <div class="space-y-2">
                <p class="text-sm/snug text-grey-700">{gettext("Contact")}</p>
                <div class="space-y-2 text-base/snug text-black">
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
                <p class="text-sm/snug text-grey-700">{gettext("Correspondence address")}</p>
                <p class="text-base/snug whitespace-pre-line text-black" phx-no-format>{formatted_multiline(@counterparty.mail_address)}</p>
              </div>
            </div>
          </div>

          <.alert
            :if={@vat_id && @vat_id.problem}
            id="counterparty-vat-id-alert"
            tone="danger"
            class="mbs-6"
          >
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
        </section>

        <section class="rounded-lg bg-white p-6 shadow-card">
          <p class="mb-2 text-sm/snug text-grey-700">{gettext("Notes")}</p>
          <p class="text-base/snug whitespace-pre-line text-black" phx-no-format>{@counterparty.description || "—"}</p>
        </section>
      </div>

      <section class="flex min-h-[318px] flex-col justify-between rounded-lg bg-white p-6 shadow-card">
        <div class="space-y-6">
          <h3 class="text-base/tight font-medium text-grey-900">{gettext("Statistics")}</h3>

          <div class="space-y-1">
            <p class="text-sm/snug text-grey-700">{gettext("Total paid")}</p>
            <p class="text-xl/tight font-medium text-teal-700">
              {money_to_string(@stats.cooperation_value, @stats.currency)}
            </p>
          </div>

          <div class="grid grid-cols-2 gap-5">
            <div class="space-y-1">
              <p class="text-sm/snug text-grey-700">{gettext("Number of invoices")}</p>
              <p class="text-base/snug text-black">{@stats.invoices_count}</p>
            </div>

            <div class="space-y-1">
              <p class="text-sm/snug text-grey-700">{gettext("Average invoice amount")}</p>
              <p class="text-base/snug text-black">
                {money_to_string(@stats.average_value, @stats.currency)}
              </p>
            </div>
          </div>
        </div>

        <div class="mt-6 border-t border-grey-200 pt-4">
          <div class="flex items-center justify-between rounded-lg bg-grey-50 px-3 py-2">
            <div class="space-y-1">
              <p class="text-sm/snug text-grey-700">{gettext("Last invoice")}</p>
              <p class="text-base/snug text-black">{format_date(@stats.last_invoice_date)}</p>
            </div>

            <.icon name="hero-document-text-solid" class="size-6 text-grey-700" />
          </div>
        </div>
      </section>
    </div>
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
  # answer and the next daily run tries again.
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
  # and the next daily run tries again.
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

  defp invoices_section(assigns) do
    ~H"""
    <section class={[
      "flex flex-col rounded-lg bg-white p-6",
      @class
    ]}>
      <div class="mb-4 flex items-center justify-between gap-4">
        <h3 class="text-lg font-medium text-grey-700">{gettext("Invoices")}</h3>

        <.filter_pills label={nil} class="max-md:w-auto">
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
        <div class="py-6 text-center text-sm/snug text-grey-700">
          {gettext("No invoices for the selected filter.")}
        </div>
      <% else %>
        <div class="grid grid-cols-[220px_1fr_140px_123px_min-content] gap-x-6 gap-y-2">
          <div class="col-span-full grid grid-cols-subgrid px-2 py-1 text-sm/snug text-grey-500">
            <p>{gettext("Invoice number")}</p>
            <p class="text-left">{gettext("Issue date")}</p>
            <p class="text-right">{gettext("Amount")}</p>
            <p class="text-center">{gettext("Status")}</p>
          </div>

          <div class="col-span-full grid grid-cols-subgrid gap-y-2">
            <div
              :for={invoice <- Enum.take(@invoices, @limit)}
              :key={invoice.id}
              class="col-span-full grid grid-cols-subgrid items-center rounded-sm bg-grey-50 px-2 py-3"
            >
              <.link
                kind="unstyled"
                navigate={
                  InvoicingNavigation.sales_invoice_show_path(
                    invoice.id,
                    Navigation.counterparty_path(@counterparty.id, @params)
                  )
                }
                class="hover:underline"
              >
                {invoice.invoice_number}
              </.link>
              <p class="text-left">{format_date(invoice.issue_date)}</p>
              <p class="text-right">{money_to_string(invoice.amount)}</p>
              <div class="flex justify-center"><.invoice_status_badge invoice={invoice} /></div>
              <.link
                kind="unstyled"
                navigate={
                  InvoicingNavigation.sales_invoice_show_path(
                    invoice.id,
                    Navigation.counterparty_path(@counterparty.id, @params)
                  )
                }
                class="text-grey-500 hover:text-grey-700"
                aria-label={gettext("Open invoice %{number}", number: invoice.invoice_number)}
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

  attr :counterparty, :map, required: true
  attr :suggested_invoices, :list, required: true
  attr :params, :map, default: %{}
  attr :class, :any, default: nil

  defp suggested_invoices_section(assigns) do
    ~H"""
    <section class={["rounded-lg bg-white p-6", @class]}>
      <div class="mb-4 flex items-start justify-between gap-4">
        <div class="space-y-1">
          <h3 class="text-lg font-medium text-grey-700">{gettext("Suggested invoices to link")}</h3>
          <p class="text-sm/snug text-grey-700">
            {gettext("Found by NIP / VAT ID:")}
            <span class="font-medium text-black">{@counterparty.tax_id}</span>
          </p>
        </div>
      </div>

      <div class="grid grid-cols-[1fr_180px_140px_140px_min-content] gap-x-6 gap-y-2">
        <div class="col-span-full grid grid-cols-subgrid px-2 py-1 text-sm/snug text-grey-500">
          <p>{gettext("Invoice number")}</p>
          <p>{gettext("Buyer identifier")}</p>
          <p class="text-right">{gettext("Issue date")}</p>
          <p class="text-right">{gettext("Amount")}</p>
        </div>

        <div class="col-span-full grid grid-cols-subgrid gap-y-2">
          <div
            :for={invoice <- @suggested_invoices}
            :key={invoice.id}
            class="col-span-full grid grid-cols-subgrid items-center rounded-sm bg-grey-50 px-2 py-3"
          >
            <.link
              kind="unstyled"
              navigate={
                InvoicingNavigation.sales_invoice_show_path(
                  invoice.id,
                  Navigation.counterparty_path(@counterparty.id, @params)
                )
              }
              class="hover:underline"
            >
              {invoice_label(invoice)}
            </.link>
            <p class="truncate">{invoice.buyer_id || "—"}</p>
            <p class="text-right">{format_date(invoice.issue_date)}</p>
            <p class="text-right">{money_to_string(invoice.amount)}</p>
            <.button
              type="button"
              variant="outline"
              size="small"
              phx-click="connect_suggested_invoice"
              phx-value-invoice_id={invoice.id}
            >
              {pgettext("suggested invoice", "Link")}
            </.button>
          </div>
        </div>
      </div>
    </section>
    """
  end

  defp assign_counterparty_page(socket, counterparty, invoice_filter \\ nil) do
    scope = socket.assigns.ash_scope
    invoice_filter = invoice_filter || socket.assigns[:invoice_filter] || :all
    invoice_limit = socket.assigns[:invoice_limit] || invoice_limit()

    counterparty =
      Ash.load!(counterparty, [:display_label, :cooperation_value, :tax_id_type], scope: scope)

    stats_invoices = list_counterparty_invoices(counterparty.id, :all, scope)
    visible_invoices = list_counterparty_invoices(counterparty.id, invoice_filter, scope)
    suggested_invoices = CounterpartyInvoiceSuggestions.list_for_counterparty(counterparty, scope)

    socket
    |> assign(:counterparty, counterparty)
    |> assign(:vat_id, vat_id_status(counterparty))
    |> assign(:invoice_filter, invoice_filter)
    |> assign(:suggested_invoices, suggested_invoices)
    |> assign(:stats, build_stats(counterparty, stats_invoices))
    |> assign(:invoices, visible_invoices)
    |> assign(:page_title, counterparty.display_label)
    |> assign(:invoice_limit, invoice_limit)
  end

  defp list_counterparty_invoices(counterparty_id, invoice_filter, scope) do
    %{submission: :confirmed}
    |> maybe_put_reconciliation(invoice_filter)
    |> Invoicing.list_sales_invoices!(
      scope: scope,
      query: [filter: [counterparty_id: counterparty_id]],
      load: [:amount, :reconciliation_status]
    )
  end

  defp maybe_put_reconciliation(args, :unpaid), do: Map.put(args, :reconciliation, :pending)
  defp maybe_put_reconciliation(args, :paid), do: Map.put(args, :reconciliation, :matched)
  defp maybe_put_reconciliation(args, :all), do: args

  defp build_stats(counterparty, invoices) do
    paid_invoices = Enum.filter(invoices, &(&1.reconciliation_status == :matched))

    count = length(paid_invoices)

    {total, currency} =
      case counterparty.cooperation_value do
        %{total: total, currency: currency} -> {total, currency}
        _ -> {nil, nil}
      end

    average_value =
      case total do
        total when not is_nil(total) and count > 0 ->
          Decimal.div(total, Decimal.new(count))

        _ ->
          nil
      end

    %{
      cooperation_value: total,
      currency: currency,
      invoices_count: length(invoices),
      average_value: average_value,
      last_invoice_date: paid_invoices |> Enum.map(& &1.issue_date) |> Enum.max(Date, fn -> nil end)
    }
  end

  defp invoice_label(%{invoice_number: invoice_number}) when invoice_number not in [nil, ""], do: invoice_number

  defp invoice_label(_invoice), do: gettext("Draft without a number")

  defp invoice_status(:pending), do: {pgettext("invoice payment status", "unpaid"), "bg-rust-100 text-rust-700"}

  defp invoice_status(:skipped), do: {pgettext("invoice payment status", "skipped"), "bg-grey-200 text-grey-700"}

  defp invoice_status(:matched), do: {pgettext("invoice payment status", "paid"), "bg-teal-100 text-teal-700"}

  defp money_to_string(nil), do: "—"
  defp money_to_string(%Money{} = amount), do: Money.to_string!(amount)

  defp money_to_string(nil, _currency), do: "—"

  defp money_to_string(amount, currency) when not is_nil(currency) do
    currency
    |> Money.new(amount)
    |> Money.to_string!()
  end

  defp money_to_string(_amount, _currency), do: "—"

  defp format_date(nil), do: "—"
  defp format_date(date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp country_flag("EL"), do: country_flag("GR")
  defp country_flag("XI"), do: "🇬🇧"

  defp country_flag(code) when is_binary(code) do
    code
    |> String.upcase()
    |> String.to_charlist()
    |> Enum.map(&(&1 + 127_397))
    |> List.to_string()
  rescue
    _error -> "🏳️"
  end

  # The country is required, so every saved counterparty has one.
  defp country_label(code), do: "#{country_flag(code)} #{CountryCodes.country_name(code)}"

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

  def invoice_status_badge(assigns) do
    {label, class_name} = invoice_status(assigns.invoice.reconciliation_status)
    assigns = assign(assigns, :label, label)
    assigns = assign(assigns, :class_name, class_name)

    ~H"""
    <span class={[
      "inline-flex min-w-[123px] items-center justify-center rounded-full px-4 py-1 text-sm/snug",
      @class_name
    ]}>
      {@label}
    </span>
    """
  end
end
