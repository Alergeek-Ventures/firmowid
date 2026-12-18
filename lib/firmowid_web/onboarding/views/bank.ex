defmodule FirmowidWeb.Onboarding.Views.Bank do
  @moduledoc """
  The bank step of the sign-up flow (Figma "07 – Bank"): the visitor picks their bank, goes to its
  login and comes back (see `FirmowidWeb.Onboarding.Controllers.BankController`), or skips. The
  banks, the redirect and the states are those of the first steps of a company, over the draft
  instead of an organization: `Core.list_onboarding_banks/1`, `Core.start_onboarding_bank/4`. While
  GoCardless still processes the consent the step waits, and the draft's broadcast tells it the
  answer (`Core.subscribe_onboarding_draft/1`).
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Onboarding.Components.Notice
  import FirmowidWeb.Onboarding.Components.StepPage
  import FirmowidWeb.Organization.Components.BankCard

  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Degradation
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Plugs.ClientAddress
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.DraftChanges

  # The banks most Polish companies use come first; the rest keep GoCardless's order.
  # GoCardless's mock bank, listed only in development, leads them.
  @popular_banks [
    "sandbox finance",
    "pko",
    "mbank",
    "ing",
    "santander",
    "pekao",
    "millennium",
    "alior",
    "credit agricole"
  ]

  # How long the stamp is left to press before the next step opens.
  @stamping_ms 700

  @impl true
  def mount(params, session, socket) do
    draft = socket.assigns.onboarding_draft

    case Navigation.guard(draft, :bank) do
      {:redirect, path} ->
        {:ok, push_patch(socket, to: path)}

      :ok ->
        {:ok,
         socket
         |> assign(
           client_ip: session[ClientAddress.session_key()],
           focused: true,
           no_padding: true,
           page_title: pgettext("registration", "Bank"),
           query: "",
           pressed: [],
           failed_id: params["blad"],
           error_dismissed?: false,
           institutions: socket.assigns[:institutions] || [],
           institutions_failed?: false
         )
         |> subscribe(draft)
         |> assign_state(draft)
         |> assign_institutions()}
    end
  end

  # Only the connected view hears the answer of the bank, and one subscription is enough.
  defp subscribe(socket, draft) do
    if connected?(socket) and not Map.get(socket.assigns, :subscribed?, false) do
      Core.subscribe_onboarding_draft(draft.id)
      assign(socket, :subscribed?, true)
    else
      socket
    end
  end

  defp assign_state(socket, draft) do
    socket =
      assign(socket,
        onboarding_draft: draft,
        card: CardData.from_draft(draft),
        stamped: CardData.stamped(draft)
      )

    if draft.bank_state == :connected and socket.assigns.pressed == [] do
      draft = Core.update_onboarding_draft!(draft, %{last_step: Navigation.advance(draft, :bank)})
      Process.send_after(self(), :go_on, @stamping_ms)
      assign(socket, onboarding_draft: draft, pressed: [:bank])
    else
      socket
    end
  end

  # Without the list the step still offers its skip; coming back to it tries again.
  defp assign_institutions(%{assigns: %{institutions: [], onboarding_draft: draft}} = socket) do
    if connected?(socket) do
      case Core.list_onboarding_banks(draft) do
        {:ok, institutions} ->
          assign(socket, institutions: institutions, institutions_failed?: false)

        {:error, error} ->
          Degradation.report(error, :bank_institutions)
          assign(socket, :institutions_failed?, true)
      end
    else
      socket
    end
  end

  defp assign_institutions(socket), do: socket

  @impl true
  def handle_event("szukaj", %{"query" => query}, socket), do: {:noreply, assign(socket, :query, query)}

  def handle_event("polacz", %{"id" => institution_id, "days" => days}, socket) do
    draft = socket.assigns.onboarding_draft

    if within_limit?(socket) do
      start(socket, draft, institution_id, days)
    else
      {:noreply,
       LiveToast.put_toast(
         socket,
         :error,
         pgettext("registration", "Too many attempts. Try again in a few minutes.")
       )}
    end
  end

  # The bank is not on the list: no stamp, and the step is done.
  def handle_event("pomin", _params, socket) do
    draft = socket.assigns.onboarding_draft

    draft =
      Core.update_onboarding_draft!(draft, %{
        bank_state: :skipped,
        last_step: Navigation.advance(draft, :bank)
      })

    {:noreply, socket |> assign(:onboarding_draft, draft) |> push_patch(to: Navigation.next_path(:bank))}
  end

  # The consent is still being processed: the visitor goes on and the stamp comes by itself.
  def handle_event("dalej", _params, socket) do
    draft = socket.assigns.onboarding_draft
    draft = Core.update_onboarding_draft!(draft, %{last_step: Navigation.advance(draft, :bank)})

    {:noreply, socket |> assign(:onboarding_draft, draft) |> push_patch(to: Navigation.next_path(:bank))}
  end

  # A visitor who came back from the bank without giving consent picks a bank again. The reset
  # forgets the requisition, so its checks stop and a late answer no longer finds the draft.
  def handle_event("wybierz-ponownie", _params, socket) do
    draft = Core.update_onboarding_draft!(socket.assigns.onboarding_draft, %{bank_state: :none})
    {:noreply, assign_state(socket, draft)}
  end

  def handle_event("zamknij", _params, socket), do: {:noreply, assign(socket, :error_dismissed?, true)}

  # An anonymous visitor may start a requisition only so often, as they may ask KSeF or look
  # companies up: per address, twenty an hour.
  @starts_per_hour 20
  defp within_limit?(socket) do
    match?(
      {:allow, _count},
      CompanyLookupRateLimiter.hit(
        "bank:#{socket.assigns.client_ip}",
        to_timeout(hour: 1),
        @starts_per_hour
      )
    )
  end

  defp start(socket, draft, institution_id, days) do
    # GoCardless appends its own query to the redirect, so the bank is named in the path.
    return_url = Endpoint.url() <> Navigation.bank_return_path(institution_id)

    case Core.start_onboarding_bank(draft, institution_id, String.to_integer(days), return_url) do
      {:ok, link} ->
        {:noreply, redirect(socket, external: link)}

      {:error, error} ->
        Degradation.report(error, :bank_connection)

        {:noreply,
         LiveToast.put_toast(
           socket,
           :error,
           gettext("An error occurred while connecting the bank account. Try again.")
         )}
    end
  end

  @impl true
  def handle_info(:go_on, socket), do: {:noreply, push_patch(socket, to: Navigation.next_path(:bank))}

  def handle_info({:onboarding_draft_changed, %{id: id}}, %{assigns: %{onboarding_draft: %{id: id}}} = socket) do
    DraftChanges.reload(socket, &assign_state/2)
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp visible(institutions, query) do
    query = query |> String.trim() |> String.downcase()

    institutions
    |> Enum.filter(&(query == "" or String.contains?(String.downcase(&1.name), query)))
    |> Enum.sort_by(&popularity(String.downcase(&1.name)))
    |> Enum.take(10)
  end

  defp popularity(name), do: Enum.find_index(@popular_banks, &String.starts_with?(name, &1)) || length(@popular_banks)

  defp failed_bank(%{failed_id: id, institutions: institutions}) when is_binary(id),
    do: Enum.find(institutions, &(&1.id == id))

  defp failed_bank(_assigns), do: nil

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :failed_bank, failed_bank(assigns))

    ~H"""
    <.step_page
      step_id="step-bank"
      current_user={assigns[:current_user]}
      bars={Navigation.bars(:bank)}
      back={Navigation.previous_path(:bank)}
      back_id="bank-back"
      back_patch
      login_path={Navigation.header_login_path(@onboarding_draft, :bank)}
      card={@card}
      stamped={@stamped}
      pressed={@pressed}
      active={:bank}
      industry={@onboarding_draft.industry || :services}
      register={@onboarding_draft.registry_snapshot != nil}
    >
      <%= if @onboarding_draft.bank_state in [:connecting, :connected] do %>
        <.waiting state={@onboarding_draft.bank_state} />
      <% else %>
        <.picker {assigns} />
      <% end %>
      <:action :if={@onboarding_draft.bank_state == :connecting}>
        <.next_button button_id={nil} />
      </:action>
    </.step_page>
    """
  end

  attr :state, :atom, required: true

  defp waiting(assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]">
        <%= if @state == :connected do %>
          {gettext("The bank is connected.")}
        <% else %>
          {gettext("Waiting for the bank's consent.")}
        <% end %>
      </h1>
      <p class="text-base/[22px] text-grey-700">
        <%= if @state == :connected do %>
          {gettext("Transfers will be matched with invoices automatically.")}
        <% else %>
          {gettext(
            "The bank confirms the consent within a minute or two. The stamp will appear by itself."
          )}
        <% end %>
      </p>
      <p :if={@state == :connecting} class="flex flex-wrap items-center gap-1.5 text-sm/[1.125rem]">
        <.button
          id="bank-again"
          variant="unstyled"
          type="button"
          phx-click="wybierz-ponownie"
          class="cursor-pointer rounded font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
        >
          {pgettext("registration", "Choose another bank")}
        </.button>
        <span class="text-grey-400" aria-hidden="true">·</span>
        <.button
          id="bank-skip"
          variant="unstyled"
          type="button"
          phx-click="pomin"
          class="cursor-pointer rounded font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
        >
          {gettext("Skip for now")}
        </.button>
      </p>
    </div>
    <.next_button :if={@state == :connecting} class="max-lg:hidden" />
    """
  end

  attr :class, :any, default: nil
  # The step page repeats the button in its action bar for phones; one copy must not take the id.
  attr :button_id, :any, default: "bank-next"

  defp next_button(assigns) do
    ~H"""
    <.button
      id={@button_id}
      variant="special"
      type="button"
      phx-click="dalej"
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {pgettext("registration", "Next")}
      <.figma_icon name="chevron_right" class="size-5" />
    </.button>
    """
  end

  defp picker(assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:max-w-[404px] lg:text-[42px]/12 lg:tracking-[-1.05px]">
        {pgettext("registration", "Connect the company account.")}
      </h1>
      <p class="text-base/[22px] text-grey-700">
        {pgettext(
          "registration",
          "We'll check which invoices are already paid and which are waiting for a transfer."
        )}
      </p>
    </div>

    <.notice
      :if={@onboarding_draft.bank_state == :failed and not @error_dismissed?}
      id="bank-notice"
      kind={:error}
      title={
        if @failed_bank,
          do:
            pgettext("registration", "Could not connect to the bank %{bank}.",
              bank: @failed_bank.name
            ),
          else: gettext("Could not connect to the bank.")
      }
      body={
        gettext(
          "Logging in to the bank was interrupted or expired. Try again or choose another bank."
        )
      }
      dismiss="zamknij"
    />
    <.notice
      :if={@onboarding_draft.bank_state != :failed}
      id="bank-info"
      kind={:info}
      body={
        pgettext(
          "registration",
          "Read-only access. We see transfers, but we won't order any payment."
        )
      }
    />

    <div class="flex flex-col gap-2">
      <.form for={%{}} id="bank-search" phx-change="szukaj">
        <label class="flex h-10 items-center gap-2 rounded border border-grey-200 bg-grey-100 p-2 focus-within:border-grey-900">
          <Lucideicons.search class="size-6 shrink-0 text-grey-700" aria-hidden="true" />
          <span class="sr-only">{gettext("Search for your bank")}</span>
          <input
            name="query"
            value={@query}
            phx-debounce="150"
            placeholder={gettext("Search for your bank")}
            autocomplete="off"
            class="w-full min-w-0 border-0 bg-transparent p-0 text-sm text-grey-700 placeholder:text-grey-400 focus:ring-0"
          />
        </label>
      </.form>
      <div id="bank-results" class="grid grid-cols-2 gap-2">
        <div
          :if={@institutions_failed?}
          class="col-span-2 flex flex-col items-center gap-1 rounded border border-dashed border-grey-300 px-6 py-8 text-center"
        >
          <Lucideicons.search_x class="size-6 text-grey-500" aria-hidden="true" />
          <p class="text-sm/5 text-grey-600">
            {gettext("We cannot load the banks right now. Try again in a moment or skip this step.")}
          </p>
        </div>
        <div
          :if={visible(@institutions, @query) == [] and @institutions != []}
          class="col-span-2 flex flex-col items-center gap-1 rounded border border-dashed border-grey-300 px-6 py-8 text-center"
        >
          <Lucideicons.search class="size-6 text-grey-900" aria-hidden="true" />
          <p class="mt-2 text-sm/5 font-medium text-grey-900">
            {gettext("We did not find “%{query}”.", query: String.trim(@query))}
          </p>
          <p class="text-sm/5 text-grey-600">
            {pgettext(
              "registration",
              "Not every bank offers a connection. Skip this step - you'll upload the statement later in Transactions."
            )}
          </p>
        </div>
        <.button
          :for={institution <- visible(@institutions, @query)}
          id={"institution-#{institution.id}"}
          type="button"
          variant="unstyled"
          phx-click="polacz"
          phx-value-id={institution.id}
          phx-value-days={institution.transaction_total_days}
          phx-disable-with
          class={[
            "flex min-h-12 min-w-0 items-center gap-3 rounded border bg-white px-3 py-2 text-left text-sm text-grey-900 transition-colors hover:border-black focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black",
            if(institution.id == @failed_id and @onboarding_draft.bank_state == :failed,
              do: "border-black",
              else: "border-grey-200"
            )
          ]}
        >
          <.bank_card name={institution.name} institution_id={institution.id} />
          <%!-- Two lines, so banks sharing a first word stay apart on a phone. --%>
          <span class="line-clamp-2 min-w-0" title={institution.name}>{institution.name}</span>
        </.button>
      </div>
    </div>
    <p class="flex flex-wrap items-center gap-1.5 text-sm/[1.125rem]">
      <span class="text-grey-600">{gettext("Your bank is not on the list?")}</span>
      <.button
        id="bank-skip"
        variant="unstyled"
        type="button"
        phx-click="pomin"
        class="cursor-pointer rounded font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
      >
        {gettext("Skip for now")}
      </.button>
    </p>
    """
  end
end
