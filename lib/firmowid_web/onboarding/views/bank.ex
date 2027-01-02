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
  import FirmowidWeb.DesignSystem.Components.Notice
  import FirmowidWeb.Onboarding.Components.StepPage
  import FirmowidWeb.Organization.Components.BankCard
  import FirmowidWeb.Organization.Components.BankEntry

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft.Steps
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Degradation
  alias FirmowidWeb.BankSync.Utilities.ConnectionError
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Plugs.ClientAddress
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.DraftChanges
  alias FirmowidWeb.Organization.Utilities.BankPicker

  # How long the stamp is left to press before the next step opens.
  @stamping_ms 700

  @impl true
  def mount(params, session, socket) do
    draft = socket.assigns.onboarding_draft

    case Navigation.guard(draft, :bank) do
      {:redirect, path} ->
        {:ok, push_patch(socket, to: path)}

      :ok ->
        socket = DraftChanges.subscribe(socket, draft)

        # Read again: the bank may have answered while the visitor was on a step that does not listen.
        draft = Core.get_onboarding_draft!(socket.assigns.onboarding_draft_token) || draft

        {:ok,
         socket
         |> assign(
           onboarding_draft: draft,
           advancing?: false,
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
         |> assign_state(draft)
         |> press_on_arrival(draft)
         |> assign_institutions()}
    end
  end

  defp assign_state(socket, draft) do
    before = socket.assigns.onboarding_draft.bank_state

    socket =
      assign(socket,
        onboarding_draft: draft,
        card: CardData.from_draft(draft),
        stamped: CardData.stamped(draft)
      )

    # Only a consent that comes in before the visitor's eyes moves on by itself.
    if draft.bank_state == :connected and before != :connected,
      do: press(socket, draft),
      else: socket
  end

  # Coming back from the bank with the consent given counts as seeing it made, once.
  defp press_on_arrival(socket, draft) do
    if connected?(socket) and socket.assigns[:arrived?] == true and draft.bank_state == :connected and
         not Steps.reached?(draft, :bank),
       do: press(socket, draft),
       else: socket
  end

  defp press(socket, draft) do
    draft = Core.update_onboarding_draft!(draft, %{step: :bank})
    Process.send_after(self(), {:go_on, :bank}, @stamping_ms)
    assign(socket, onboarding_draft: draft, pressed: [:bank], advancing?: true)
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

  # The bank is not on the list or refused: no stamp, and the step is done.
  def handle_event("pomin", _params, socket) do
    draft = Core.skip_onboarding_bank!(socket.assigns.onboarding_draft)

    {:noreply, socket |> assign(:onboarding_draft, draft) |> push_patch(to: Navigation.next_path(:bank))}
  end

  # The consent is still being processed: the visitor goes on and the stamp comes by itself.
  def handle_event("dalej", _params, socket) do
    draft = socket.assigns.onboarding_draft
    draft = Core.update_onboarding_draft!(draft, %{step: :bank})

    {:noreply, socket |> assign(:onboarding_draft, draft) |> push_patch(to: Navigation.next_path(:bank))}
  end

  # A visitor who waits for a consent that may never come, as after closing the bank's page, picks a bank
  # again. The requisition is forgotten, so a consent given there later finds no draft. The draft is read
  # afresh: a consent that came in meanwhile stands.
  def handle_event("wybierz-ponownie", _params, socket) do
    case Core.get_onboarding_draft!(socket.assigns.onboarding_draft_token) do
      nil ->
        {:noreply, redirect(socket, to: Navigation.path(:bank))}

      %{bank_state: state} = draft when state in [:connecting, :failed] ->
        draft = Core.restart_onboarding_bank!(draft)

        {:noreply, socket |> assign(failed_id: nil) |> assign_state(draft) |> assign_institutions()}

      draft ->
        {:noreply, assign_state(socket, draft)}
    end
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
           ConnectionError.text(error, gettext("Could not connect the bank account. Try again."))
         )}
    end
  end

  @impl true
  def handle_info({:onboarding_draft_changed, %{id: id}}, %{assigns: %{onboarding_draft: %{id: id}}} = socket) do
    DraftChanges.reload(socket, &assign_state/2)
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  # The address names the bank for a draft from before it kept the bank itself.
  defp tried_id(assigns), do: assigns.onboarding_draft.bank_institution_id || assigns.failed_id

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :tried_id, tried_id(assigns))

    ~H"""
    <.step_page
      step_id="step-bank"
      current_user={assigns[:current_user]}
      bars={Navigation.bars(:bank)}
      back={Navigation.previous_path(:bank)}
      back_id="bank-back"
      back_patch
      card={@card}
      stamped={@stamped}
      pressed={@pressed}
      active={:bank}
      register={@onboarding_draft.registry_snapshot != nil}
    >
      <%= if @onboarding_draft.bank_state in [:connecting, :connected] do %>
        <.waiting state={@onboarding_draft.bank_state} />
        <.next_step_button
          :if={@onboarding_draft.bank_state == :connected and not @advancing?}
          step={:bank}
          id="bank-continue"
          class="max-lg:hidden"
        />
      <% else %>
        <.picker {assigns} />
      <% end %>

      <:action :if={@onboarding_draft.bank_state == :connected and not @advancing?}>
        <.next_step_button step={:bank} />
      </:action>
    </.step_page>
    """
  end

  attr :state, :atom, required: true

  defp waiting(assigns) do
    ~H"""
    <div class="flex flex-col gap-4">
      <h1 class="page-title">
        <%= if @state == :connected do %>
          {pgettext("registration", "The bank is connected.")}
        <% else %>
          {gettext("Waiting for the bank's consent.")}
        <% end %>
      </h1>
      <p class="role-lead text-grey-700">
        <%= if @state == :connected do %>
          {gettext("Transfers will be matched with invoices automatically.")}
        <% else %>
          {gettext(
            "The bank confirms the consent within a minute or two. The stamp will appear by itself."
          )}
        <% end %>
      </p>
    </div>
    <div :if={@state == :connecting} class="-mt-3 flex flex-col items-start gap-2 text-sm">
      <p class="flex flex-wrap items-center gap-1.5">
        <span class="text-grey-600">{pgettext("registration", "Don't want to wait?")}</span>
        <.button
          id="bank-next"
          variant="unstyled"
          type="button"
          phx-click="dalej"
          phx-value-step="bank"
          class={waiting_link_styles()}
        >
          {pgettext("registration", "Go on")}
        </.button>
      </p>
      <.button
        id="bank-again"
        variant="unstyled"
        type="button"
        phx-click="wybierz-ponownie"
        phx-value-step="bank"
        class={waiting_link_styles()}
      >
        {pgettext("registration", "Choose another bank")}
      </.button>
    </div>
    """
  end

  defp waiting_link_styles,
    do:
      "cursor-pointer rounded font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"

  defp picker(assigns) do
    assigns =
      assign(assigns,
        failed_bank: Enum.find(assigns.institutions, &(&1.id == assigns.tried_id)),
        other_entry: BankPicker.other_entry(assigns.institutions, assigns.tried_id)
      )

    ~H"""
    <div class="flex flex-col gap-4">
      <h1 class="page-title lg:max-w-[404px]">
        {pgettext("registration", "Connect the company account.")}
      </h1>
      <p class="role-lead text-grey-700">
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
      body={failure_body(assigns)}
      dismiss="zamknij"
    />
    <%!-- Back from a bank that never answered, before the second try. --%>
    <.notice
      :if={@onboarding_draft.bank_state != :failed and @other_entry}
      id="bank-other-entry-notice"
      kind={:info}
      body={second_try_body(assigns)}
    />
    <.notice
      :if={@onboarding_draft.bank_state != :failed and !@other_entry}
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
          <Lucideicons.search class="size-6 shrink-0 text-grey-500" aria-hidden="true" />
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
          <Lucideicons.search class="size-6 text-black" aria-hidden="true" />
          <p class="mt-2 text-sm role-secondary">
            {gettext("We cannot load the banks right now. Try again in a moment or skip this step.")}
          </p>
        </div>
        <div
          :if={BankPicker.visible(@institutions, @query) == [] and @institutions != []}
          class="col-span-2 flex flex-col items-center gap-1 rounded border border-dashed border-grey-300 px-6 py-8 text-center"
        >
          <Lucideicons.search class="size-6 text-black" aria-hidden="true" />
          <p class="mt-2 text-sm font-medium text-grey-900">
            {gettext("We did not find “%{query}”.", query: String.trim(@query))}
          </p>
          <p class="text-sm text-grey-600">
            {pgettext(
              "registration",
              "Not every bank offers a connection. Skip this step - you'll upload the statement later in Transactions."
            )}
          </p>
        </div>
        <.button
          :for={institution <- BankPicker.visible(@institutions, @query)}
          id={"institution-#{institution.id}"}
          type="button"
          variant="unstyled"
          phx-click="polacz"
          phx-value-id={institution.id}
          phx-value-days={institution.transaction_total_days}
          phx-disable-with
          class={[
            "flex min-h-12 min-w-0 items-center gap-3 rounded border bg-white px-3 py-2 text-left text-sm text-grey-900 transition-colors hover:border-black focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black",
            if(institution.id == @tried_id and @onboarding_draft.bank_state == :failed,
              do: "border-black",
              else: "border-grey-200"
            )
          ]}
        >
          <.bank_card name={institution.name} institution_id={institution.id} />
          <.bank_label institution={institution} />
        </.button>
      </div>
    </div>
    <p class="flex flex-wrap items-center gap-1.5 text-sm">
      <span class="text-grey-600">{gettext("Your bank is not on the list?")}</span>
      <.button
        id="bank-skip"
        variant="unstyled"
        type="button"
        phx-click="pomin"
        phx-value-step="bank"
        class="cursor-pointer rounded font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
      >
        {gettext("Skip for now")}
      </.button>
    </p>
    """
  end

  defp second_try_body(assigns) do
    ~H"""
    <.other_entry_hint institution={@other_entry} event="polacz" />
    """
  end

  # The skip below the banks is off the screen on most phones, so the message offers it too.
  defp failure_body(assigns) do
    ~H"""
    {pgettext(
      "registration",
      "Logging in to the bank was interrupted or expired. Try again, choose another bank or connect the bank later."
    )}
    <div :if={@other_entry} class="mt-2">
      <.other_entry_hint institution={@other_entry} event="polacz" />
    </div>
    <.button
      id="bank-notice-skip"
      variant="unstyled"
      type="button"
      phx-click="pomin"
      phx-value-step="bank"
      class="mt-1 block cursor-pointer rounded py-1 font-medium underline underline-offset-2 hover:no-underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
    >
      {gettext("Skip for now")}
    </.button>
    """
  end
end
