defmodule FirmowidWeb.Onboarding.Views.Plan do
  @moduledoc """
  The plan step of the sign-up flow (Figma "08 – Plan"): what the Free plan holds, told
  before the visitor creates an account. "Continue" records that they got this far; the steps
  after it do not exist yet.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analytics
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CardData

  @impl true
  def mount(_params, _session, socket) do
    draft = socket.assigns.onboarding_draft

    case Navigation.guard(draft, :plan) do
      {:redirect, path} ->
        {:ok, push_patch(socket, to: path)}

      :ok ->
        {:ok,
         assign(socket,
           # A page of its own, without the app's padding.
           focused: true,
           no_padding: true,
           page_title: pgettext("registration", "Free plan"),
           card: CardData.from_draft(draft),
           stamped: CardData.stamped(draft)
         )}
    end
  end

  @impl true
  def handle_event("kontynuuj", _params, socket) do
    draft = socket.assigns.onboarding_draft
    draft = Core.update_onboarding_draft!(draft, %{last_step: Navigation.advance(draft, :plan)})
    socket = assign(socket, :onboarding_draft, draft)

    case socket.assigns[:current_user] do
      # Someone who has an account does not log in again: the company is founded right here.
      %{} = user -> {:noreply, found_company(socket, draft, user)}
      nil -> {:noreply, push_navigate(socket, to: Navigation.next_path(:plan))}
    end
  end

  defp found_company(socket, draft, user) do
    case Core.finalize_onboarding_draft(draft.id, user, actor: user) do
      {:ok, %{organization: organization, ksef_state: ksef_state, bank_state: bank_state}} ->
        Analytics.capture_onboarding_founded(user, organization, ksef_state, bank_state)
        push_navigate(socket, to: Navigation.ready_path(organization.id))

      {:ok, %{error: _other}} ->
        put_flash(
          socket,
          :error,
          pgettext("registration", "We couldn't set up the company. Check the earlier steps.")
        )

      # The transaction was rolled back: the draft is as it was, and the visitor may try again.
      {:error, _error} ->
        put_flash(
          socket,
          :error,
          pgettext("registration", "We couldn't set up the company. Check the earlier steps.")
        )
    end
  end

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
      login_path={Navigation.header_login_path(@onboarding_draft, :plan)}
      card={@card}
      stamped={@stamped}
      industry={@onboarding_draft.industry || :services}
      register={@onboarding_draft.registry_snapshot != nil}
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]">
          {pgettext("registration", "You're starting")}<br />
          {pgettext("registration", "for free.")}
        </h1>
        <p class="text-base/[22px] text-grey-700">
          {pgettext(
            "registration",
            "The Free plan needs no card and does not end after a trial period."
          )}
        </p>
      </div>

      <dl class="flex flex-col overflow-clip rounded-sm border border-grey-200 bg-white text-sm/5">
        <div
          :for={{label, value} <- limits()}
          class="flex items-center justify-between gap-4 border-b border-grey-200 px-4 py-3 last:border-b-0"
        >
          <dt class="text-grey-700">{label}</dt>
          <dd class="font-medium whitespace-nowrap text-grey-900">{value}</dd>
        </div>
      </dl>

      <div class="flex flex-col gap-2 text-sm/5">
        <h2 class="font-medium text-grey-900">
          {pgettext("registration", "When will you need a paid plan?")}
        </h2>
        <p class="text-grey-700">
          {pgettext(
            "registration",
            "Only when the company outgrows the Free plan: a third person on the team, a second bank account or a fourth project. We'll write to you before you reach a limit."
          )}
        </p>
      </div>

      <.continue_button id="plan-continue" class="max-lg:hidden" />

      <:action>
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
