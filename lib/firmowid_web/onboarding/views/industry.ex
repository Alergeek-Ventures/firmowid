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
  import FirmowidUI.Components.Inputs, only: [input: 1]
  import FirmowidWeb.Onboarding.Components.Field
  import FirmowidWeb.Onboarding.Components.Option
  import FirmowidWeb.Onboarding.Components.Reveal
  import FirmowidWeb.Onboarding.Components.Segmented
  import FirmowidWeb.Onboarding.Components.StepPage
  import FirmowidWeb.Onboarding.Utilities.CardData, only: [industry_name: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Core
  alias Firmowid.Invoicing.VatExemption, as: VatExemptionTypes
  alias FirmowidWeb.Invoicing.Utilities.VatExemption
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
           # As in the old first steps: the industry the PKD suggests is chosen at first (services when the
           # register gives none), and billing by the hour follows it until the visitor answers that question.
           industry: draft.industry || suggested_industry(draft) || :services,
           pkd: pkd_code(draft),
           suggested: suggested_industry(draft),
           bills_hourly:
             if(draft.industry,
               do: draft.bills_hourly || false,
               else: (suggested_industry(draft) || :services) == :services
             ),
           hourly_chosen?: not is_nil(draft.industry),
           vat_payer?: draft.is_vat_payer != false,
           # What the old first steps ask of a company exempt from VAT: the kind of exemption (art. 113
           # unless another is chosen) and, for "other", its legal basis.
           exemption_type: draft.vat_exemption_type |> Kernel.||(:art_113) |> Atom.to_string(),
           exemption_basis: draft.vat_exemption_basis || "",
           basis_error: nil,
           pressed: [],
           stamping?: false
         )
         |> derive()}
    end
  end

  @impl true
  def handle_event("wybierz-branze", %{"choice" => value}, socket) do
    industry = Map.fetch!(@industries, value)
    socket = assign(socket, :industry, industry)

    socket =
      if socket.assigns.hourly_chosen?,
        do: socket,
        else: assign(socket, :bills_hourly, industry == :services)

    {:noreply, derive(socket)}
  end

  def handle_event("godziny", %{"choice" => value}, socket) do
    {:noreply, socket |> assign(bills_hourly: value == "true", hourly_chosen?: true) |> derive()}
  end

  def handle_event("vat", %{"choice" => value}, socket) do
    {:noreply, socket |> assign(:vat_payer?, value == "payer") |> derive()}
  end

  def handle_event("zwolnienie", params, socket) do
    type = params["vat_exemption_type"]

    type =
      if type in Enum.map(VatExemptionTypes.valid_types(), &Atom.to_string/1),
        do: type,
        else: socket.assigns.exemption_type

    {:noreply,
     assign(socket,
       exemption_type: type,
       exemption_basis: params["vat_exemption_basis"] || socket.assigns.exemption_basis,
       basis_error: nil
     )}
  end

  def handle_event("przybij", _params, %{assigns: %{industry: nil}} = socket), do: {:noreply, socket}

  def handle_event("przybij", _params, %{assigns: %{stamping?: true}} = socket), do: {:noreply, socket}

  def handle_event("przybij", _params, socket) do
    if basis_missing?(socket.assigns),
      do: {:noreply, assign(socket, :basis_error, gettext("Provide the legal basis for the VAT exemption."))},
      else: save_answers(socket)
  end

  # The legal basis of the other kind is required, as the company asks it of itself: spaces alone are none.
  defp basis_missing?(%{vat_payer?: false, exemption_type: "other", exemption_basis: basis}),
    do: String.trim(basis || "") == ""

  defp basis_missing?(_assigns), do: false

  defp save_answers(socket) do
    assigns = socket.assigns
    exempt? = not assigns.vat_payer?

    draft =
      Core.update_onboarding_draft!(assigns.onboarding_draft, %{
        industry: assigns.industry,
        bills_hourly: assigns.bills_hourly,
        is_vat_payer: assigns.vat_payer?,
        vat_exemption_type: if(exempt?, do: String.to_existing_atom(assigns.exemption_type)),
        vat_exemption_basis:
          if(exempt? and assigns.exemption_type == "other",
            do: String.trim(assigns.exemption_basis)
          ),
        last_step: Navigation.advance(assigns.onboarding_draft, :industry)
      })

    Process.send_after(self(), :go_on, @stamping_ms)

    {:noreply, socket |> assign(onboarding_draft: draft, pressed: [:industry], stamping?: true) |> derive()}
  end

  # The PKD the register gave stands first in the activity it saved ("62.01.Z Programowanie").
  defp pkd_code(%{registry_snapshot: %{"activity" => activity}}) when is_binary(activity),
    do: activity |> String.split(" ", parts: 2) |> hd()

  defp pkd_code(_draft), do: nil

  defp suggested_industry(draft) do
    if pkd = pkd_code(draft), do: IndustryTemplate.industry_for_pkd(pkd)
  end

  @impl true
  def handle_info(:go_on, socket), do: {:noreply, push_patch(socket, to: Navigation.next_path(:industry))}

  # The KSeF and bank steps subscribe the flow to the draft's changes, which also arrive here when the
  # visitor comes back; this step has nothing to show of them.
  def handle_info({:onboarding_draft_changed, _state}, socket), do: {:noreply, socket}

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

      <.form
        for={%{}}
        id="industry-form"
        phx-change="zwolnienie"
        phx-submit="przybij"
        class="flex flex-col gap-6"
      >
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
            note={@pkd && @suggested == industry && gettext("matches PKD %{code}", code: @pkd)}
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

        <div class="flex flex-col">
          <.segmented
            id="vat"
            label="VAT"
            event="vat"
            selected={if @vat_payer?, do: "payer", else: "exempt"}
          >
            <:segment value="payer">{pgettext("registration", "Active VAT payer")}</:segment>
            <:segment value="exempt">{pgettext("registration", "Exempt from VAT")}</:segment>
          </.segmented>

          <%!-- What the old first steps show after "Exempt from VAT": the kind of exemption and, for "other", its basis. --%>
          <.reveal :if={!@vat_payer?} id="reveal-vat-exemption" animate>
            <div class="flex flex-col">
              <div class="flex flex-col gap-1.5">
                <label for="vat-exemption-type" class="text-sm/[1.35] text-grey-700">
                  {gettext("VAT exemption")}
                </label>
                <.input
                  id="vat-exemption-type"
                  type="select"
                  name="vat_exemption_type"
                  value={@exemption_type}
                  options={VatExemption.options()}
                />
              </div>
              <.reveal :if={@exemption_type == "other"} id="reveal-vat-basis" animate>
                <.onboarding_field
                  id="vat-exemption-basis"
                  name="vat_exemption_basis"
                  label={gettext("Legal basis for the VAT exemption")}
                  value={@exemption_basis}
                  maxlength="256"
                  autocomplete="off"
                  error={@basis_error}
                />
              </.reveal>
            </div>
          </.reveal>
        </div>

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
