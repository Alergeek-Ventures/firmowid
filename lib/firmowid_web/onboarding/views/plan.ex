defmodule FirmowidWeb.Onboarding.Views.Plan do
  @moduledoc """
  The plan step of the sign-up flow (Figma "08 – Plan"): what the Free plan holds. "Continue"
  records that the visitor got this far and founds the company of the draft, for the account
  they signed in with, then leads to the screen that says it is ready.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.Notice
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analytics
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias FirmowidWeb.Billing.Utilities.Worksheet
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.DraftChanges

  @impl true
  def mount(_params, _session, socket) do
    draft = socket.assigns.onboarding_draft

    case Navigation.guard(draft, :plan) do
      {:redirect, path} ->
        {:ok, push_patch(socket, to: path)}

      :ok ->
        socket = DraftChanges.subscribe(socket, draft)
        draft = Core.get_onboarding_draft!(socket.assigns.onboarding_draft_token) || draft

        {:ok,
         socket
         |> assign(pressed: [], founded?: false)
         |> assign_draft(draft)
         |> assign(
           # A page of its own, without the app's padding.
           focused: true,
           no_padding: true,
           page_title: pgettext("registration", "Free plan"),
           error: nil
         )}
    end
  end

  # KSeF or the bank may answer while the plan shows: the stamp is then pressed on the card.
  defp assign_draft(socket, draft) do
    stamped = CardData.stamped(draft)
    pressed = if before = socket.assigns[:stamped], do: stamped -- before, else: []

    assign(socket,
      onboarding_draft: draft,
      card: CardData.from_draft(draft),
      stamped: stamped,
      pressed: pressed
    )
  end

  @impl true
  def handle_info({:onboarding_draft_changed, %{id: id}}, %{assigns: %{onboarding_draft: %{id: id}}} = socket) do
    DraftChanges.reload(socket, &assign_draft/2)
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  # A second press of a company already founded does nothing: the first one is on its way.
  def handle_event("kontynuuj", _params, %{assigns: %{founded?: true}} = socket), do: {:noreply, socket}

  def handle_event("kontynuuj", _params, socket) do
    case Core.get_onboarding_draft!(socket.assigns.onboarding_draft_token) do
      # Founded in another window, or moved to another device: the app knows where this account is.
      nil ->
        {:noreply, redirect(socket, to: ~p"/")}

      draft ->
        draft = Core.update_onboarding_draft!(draft, %{step: :plan})
        socket = assign(socket, onboarding_draft: draft, error: nil)

        # The account came first, so the company is founded right here.
        {:noreply, found_company(socket, draft, socket.assigns.current_user)}
    end
  end

  def handle_event("zamknij", _params, socket), do: {:noreply, assign(socket, :error, nil)}

  defp found_company(socket, draft, user) do
    case Core.finalize_onboarding_draft(draft.id, user, actor: user) do
      {:ok, %{organization: organization, ksef_state: ksef_state, bank_state: bank_state}} ->
        Analytics.capture_onboarding_founded(user, organization, ksef_state, bank_state)

        socket
        |> assign(:founded?, true)
        |> push_navigate(to: Navigation.ready_path(organization.id))

      {:ok, %{error: _other}} ->
        not_founded(socket)

      # The transaction was rolled back: the draft is as it was, and the visitor may try again.
      {:error, _error} ->
        not_founded(socket)
    end
  end

  # Told in the form, above the button (Figma "08 – Plan").
  defp not_founded(socket),
    do: assign(socket, :error, pgettext("registration", "We couldn't set up the company. Check the earlier steps."))

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-plan"
      current_user={assigns[:current_user]}
      bars={Navigation.bars(:plan)}
      back={Navigation.previous_path(:plan)}
      back_id="plan-back"
      back_patch
      card={@card}
      stamped={@stamped}
      pressed={@pressed}
      register={@onboarding_draft.registry_snapshot != nil}
    >
      <div class="flex flex-col gap-4 lg:mt-2">
        <h1 class="page-title">
          {pgettext("registration", "You're starting")}<br />
          {pgettext("registration", "for free.")}
        </h1>
        <p class="role-lead text-grey-700">
          {pgettext(
            "registration",
            "The Free plan needs no card and does not end after a trial period."
          )}
        </p>
      </div>

      <dl class="flex flex-col overflow-clip rounded-sm border border-grey-200 bg-white text-sm">
        <div
          :for={{label, value} <- limits()}
          class="flex items-center justify-between gap-4 border-b border-grey-200 px-4 py-3 last:border-b-0"
        >
          <dt class="text-grey-700">{label}</dt>
          <dd class="font-medium whitespace-nowrap text-grey-900">{value}</dd>
        </div>
      </dl>

      <div class="flex flex-col gap-2 text-sm">
        <h2 class="font-medium text-grey-900">
          {pgettext("registration", "When will you need a paid plan?")}
        </h2>
        <p class="text-grey-700">
          {pgettext(
            "registration",
            "Only when the company outgrows the Free plan: a third person on the team, a second bank account or a fourth project. We'll write to you before you reach a limit."
          )}
        </p>
        <p class="text-grey-700">{Worksheet.free_accountants_text()}</p>
      </div>

      <div role="alert" class="not-has-[*]:hidden max-lg:hidden">
        <.notice :if={@error} id="plan-notice" kind={:error} body={@error} dismiss="zamknij" />
      </div>
      <.continue_button id="plan-continue" class="max-lg:hidden" />

      <:action>
        <%!-- A phone has the button in the bottom sheet, so the message stands with it. --%>
        <div role="alert" class="mb-3 not-has-[*]:hidden">
          <.notice :if={@error} id="plan-sheet-notice" kind={:error} body={@error} dismiss="zamknij" />
        </div>
        <.continue_button />
      </:action>
    </.step_page>
    """
  end

  # The Free plan as the plans' catalog has it, worded as in Figma.
  defp limits do
    %{limits: limits, monthly_ocr_documents: ocr_documents} = PlanCatalog.plan!(:free)

    [
      {pgettext("registration", "Invoices and KSeF"), pgettext("registration", "no limit")},
      {pgettext("registration", "Users"), Integer.to_string(limits.users)},
      {pgettext("registration", "Bank accounts with transfer matching"), Integer.to_string(limits.bank_institutions)},
      {pgettext("registration", "Time tracking"),
       pgettext("registration", "up to %{count} projects", count: limits.active_projects)},
      {pgettext("registration", "Document OCR"), pgettext("registration", "%{count} per month", count: ocr_documents)}
    ]
  end

  attr :id, :string, default: nil
  attr :class, :any, default: nil

  defp continue_button(assigns) do
    ~H"""
    <.button
      id={@id}
      variant="special"
      type="button"
      phx-click="kontynuuj"
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {pgettext("registration", "Continue")}
      <.figma_icon name="chevron_right" class="size-5" />
    </.button>
    """
  end
end
