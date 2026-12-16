defmodule FirmowidWeb.Onboarding.Views.Industry do
  @moduledoc """
  The industry step of the sign-up flow (Figma "05 – Branża"): what the company does, whether it
  bills its clients by the hour and its VAT status, which the register's data pre-selects.
  "Stamp it" saves the answers in the draft, presses the industry stamp on the company card
  and goes on to the next step. A visitor whose draft has not got the company step behind it
  is sent back to it.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Onboarding.Components.Option
  import FirmowidWeb.Onboarding.Components.Segmented
  import FirmowidWeb.Onboarding.Components.StepPage
  import FirmowidWeb.Onboarding.Utilities.CardData, only: [industry_name: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CardData

  @industries %{"services" => :services, "gastronomy" => :gastronomy, "retail" => :retail}

  # How long the stamp is left to press before the next step opens.
  @stamping_ms 700

  @impl true
  def mount(_params, _session, socket) do
    draft = socket.assigns.onboarding_draft

    case Navigation.guard(draft, :industry) do
      {:redirect, path} ->
        {:ok, push_patch(socket, to: path)}

      :ok ->
        {:ok,
         socket
         |> assign(
           # A page of its own, without the app's padding.
           focused: true,
           no_padding: true,
           page_title: pgettext("registration", "Industry"),
           industry: draft.industry,
           bills_hourly: draft.bills_hourly || false,
           vat_payer?: draft.is_vat_payer != false,
           pressed: [],
           stamping?: false
         )
         |> derive()}
    end
  end

  @impl true
  def handle_event("wybierz-branze", %{"choice" => value}, socket) do
    {:noreply, socket |> assign(:industry, Map.fetch!(@industries, value)) |> derive()}
  end

  def handle_event("godziny", %{"choice" => value}, socket) do
    {:noreply, socket |> assign(:bills_hourly, value == "true") |> derive()}
  end

  def handle_event("vat", %{"choice" => value}, socket) do
    {:noreply, socket |> assign(:vat_payer?, value == "payer") |> derive()}
  end

  def handle_event("przybij", _params, %{assigns: %{industry: nil}} = socket), do: {:noreply, socket}

  def handle_event("przybij", _params, %{assigns: %{stamping?: true}} = socket), do: {:noreply, socket}

  def handle_event("przybij", _params, socket) do
    assigns = socket.assigns

    draft =
      Core.update_onboarding_draft!(assigns.onboarding_draft, %{
        industry: assigns.industry,
        bills_hourly: assigns.bills_hourly,
        is_vat_payer: assigns.vat_payer?,
        last_step: Navigation.advance(assigns.onboarding_draft, :industry)
      })

    Process.send_after(self(), :go_on, @stamping_ms)

    {:noreply, socket |> assign(onboarding_draft: draft, pressed: [:industry], stamping?: true) |> derive()}
  end

  @impl true
  def handle_info(:go_on, socket), do: {:noreply, push_patch(socket, to: Navigation.next_path(:industry))}

  # The card shows the VAT status as chosen so far, and the stamp once it is saved.
  defp derive(socket) do
    # The card shows what is chosen so far, before it is saved.
    draft = %{
      socket.assigns.onboarding_draft
      | is_vat_payer: socket.assigns.vat_payer?,
        bills_hourly: socket.assigns.bills_hourly
    }

    assign(socket, card: CardData.from_draft(draft), stamped: stamped(socket.assigns, draft))
  end

  # The stamp stands pressed only while what is chosen is what was pressed: another industry (or another
  # way of billing, which changes the stamp's text) is a preview again, until the visitor presses it.
  defp stamped(%{onboarding_draft: saved, industry: industry, bills_hourly: bills_hourly}, draft) do
    stamped = CardData.stamped(draft)

    if industry == saved.industry and bills_hourly == (saved.bills_hourly || false),
      do: stamped,
      else: List.delete(stamped, :industry)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-industry"
      current_user={assigns[:current_user]}
      bars={Navigation.bars(:industry)}
      back={Navigation.previous_path(:industry)}
      back_id="industry-back"
      back_patch
      login_path={Navigation.header_login_path(@onboarding_draft, :industry)}
      card={@card}
      stamped={@stamped}
      pressed={@pressed}
      preview={if @industry && :industry not in @stamped, do: [:industry], else: []}
      industry={@industry || @onboarding_draft.industry || :services}
      register={@onboarding_draft.registry_snapshot != nil}
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]">
          {pgettext("registration", "What does your company do?")}
        </h1>
        <p class="text-base/[22px] text-grey-700">
          {pgettext("registration", "Firmowid will adapt to your industry.")}<br />
          {pgettext("registration", "You can change it later in the company settings.")}
        </p>
      </div>

      <.form for={%{}} id="industry-form" phx-submit="przybij" class="flex flex-col gap-6">
        <.tile_group
          id="industry-group"
          label={pgettext("registration", "Industry")}
          class="flex flex-col gap-2"
        >
          <.option
            :for={{value, industry, icon, description} <- industries()}
            id={"industry-" <> value}
            size={:small}
            icon={icon}
            title={industry_name(industry)}
            description={description}
            selected={@industry == industry}
            role="radio"
            aria-checked={to_string(@industry == industry)}
            phx-click="wybierz-branze"
            phx-value-choice={value}
          />
        </.tile_group>

        <div class="flex flex-col gap-2">
          <div class="flex flex-col gap-2">
            <p id="hourly-label" class="text-sm/5 font-medium text-grey-900">
              {pgettext("registration", "Do you bill clients by the hour?")}
            </p>
            <.tile_group id="hourly-group" labelledby="hourly-label" class="flex gap-2">
              <.option
                id="hourly-yes"
                size={:small}
                title={pgettext("registration", "Yes, by the hour")}
                description={pgettext("registration", "We'll turn on Czasośledź")}
                selected={@bills_hourly}
                role="radio"
                aria-checked={to_string(@bills_hourly)}
                phx-click="godziny"
                phx-value-choice="true"
              />
              <.option
                id="hourly-no"
                size={:small}
                title={pgettext("registration", "No")}
                description={pgettext("registration", "Flat rate or goods")}
                selected={!@bills_hourly}
                role="radio"
                aria-checked={to_string(!@bills_hourly)}
                phx-click="godziny"
                phx-value-choice="false"
              />
            </.tile_group>
          </div>
          <p class="flex gap-1 px-1 text-sm/5 text-grey-600">
            <span aria-hidden="true">*</span>
            {pgettext("registration", "Czasośledź is our in-house tool for measuring working time.")}
          </p>
        </div>

        <.segmented
          id="vat"
          label="VAT"
          event="vat"
          selected={if @vat_payer?, do: "payer", else: "exempt"}
        >
          <:segment value="payer">{pgettext("registration", "Active VAT payer")}</:segment>
          <:segment value="exempt">{pgettext("registration", "Exempt from VAT")}</:segment>
        </.segmented>

        <.stamp_button industry={@industry} class="max-lg:hidden" />
      </.form>

      <:action>
        <.stamp_button industry={@industry} />
      </:action>
    </.step_page>
    """
  end

  defp industries do
    [
      {"services", :services, "projekty",
       pgettext(
         "registration",
         "We keep an eye on the costs of people, subcontractors and software."
       )},
      {"gastronomy", :gastronomy, "tort",
       pgettext("registration", "We split revenue into the dining room, delivery and catering.")},
      {"retail", :retail, "boxes_layout", pgettext("registration", "We split revenue into the shop and online sales.")}
    ]
  end

  attr :industry, :atom, required: true
  attr :class, :any, default: nil

  defp stamp_button(assigns) do
    ~H"""
    <.button
      variant="special"
      type="submit"
      form="industry-form"
      disabled={is_nil(@industry)}
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {pgettext("registration", "Stamp it")}
      <.figma_icon name="chevron_right" class="size-5" />
    </.button>
    """
  end
end
