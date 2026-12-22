defmodule FirmowidWeb.Organization.Views.Index do
  @moduledoc """
  Onboarding of an account without a company to work in, or with one more to add.

  An owner builds the company card in three steps: the path, the NIP with the
  register data it finds, and the industry, hourly billing and VAT status. Creating
  the company switches to it and continues with the first steps (KSeF, bank). An
  employee joins with an invite code instead.

  An admin who goes back from the first steps edits the company they are setting up
  in the same two steps, instead of creating another one.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Inputs
  import FirmowidUI.Components.Link
  import FirmowidWeb.Organization.Components.CompanyCard
  import FirmowidWeb.Organization.Components.MobileCardSheet
  import FirmowidWeb.Organization.Components.OnboardingHeader
  import FirmowidWeb.Organization.Components.OnboardingStep
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Core
  alias Firmowid.Core.Nip
  alias Firmowid.Core.Organization
  alias Firmowid.Degradation
  alias FirmowidWeb.Analysis.Utilities.Industry
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.Infrastructure.Hooks.RequireOrganization
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Invoicing.Utilities.VatExemption
  alias FirmowidWeb.Organization.Utilities.Navigation, as: OrganizationNavigation
  alias Phoenix.LiveView.JS

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen w-full bg-grey-100">
      <%!-- Full width, so its background covers the window at any size; the wordmark and
      the steps on top, then the form on the left and the company card on the right. --%>
      <.onboarding_header
        exit_path={@exit_path}
        step={step_number(@step)}
        back={back_path(@step, @organization)}
        connecting_client={@connecting_client}
      />

      <div class="mx-auto flex w-full max-w-[1440px] flex-col gap-8 pt-8 max-lg:pt-6">
        <div class="flex w-full flex-col gap-10 px-4 pb-[max(220px,calc(188px+var(--cookie-banner-h,0px)))] sm:px-8 lg:mx-0 lg:max-w-none lg:flex-row lg:items-start lg:justify-between lg:gap-(--onboarding-column-gap) lg:pr-(--onboarding-gutter-right) lg:pb-12 lg:pl-(--onboarding-gutter-left)">
          <section
            class="mx-auto w-full max-w-[640px] lg:mx-0 lg:w-[404px] lg:max-w-none lg:shrink-0 lg:pb-[calc(var(--cookie-banner-h,0px)-3rem)]"
            aria-live="polite"
          >
            <.onboarding_step id={"step-#{@step}"}>
              <.step_panel {assigns} />
            </.onboarding_step>
          </section>
          <div class="mx-auto hidden w-full max-w-[640px] lg:sticky lg:top-[calc(var(--onboarding-header-h)+2rem)] lg:mx-0 lg:block lg:w-auto lg:max-w-[640px] lg:min-w-0 lg:flex-1">
            <.card_for_step {assigns} />
          </div>
        </div>
      </div>

      <.mobile_card_sheet
        name={sheet_name(assigns)}
        rows={sheet_rows(assigns)}
        register={sheet_register?(assigns)}
        edit={sheet_edit(assigns)}
        stamps={sheet_stamps(assigns)}
      >
        <:action :let={suffix}>
          <.sheet_action {assigns} suffix={suffix} />
        </:action>
      </.mobile_card_sheet>
    </div>
    <.form
      for={%{}}
      id="switch-organization-form"
      action={~p"/organizacja/przelacz"}
      phx-trigger-action={not is_nil(@switch_to)}
    >
      <input type="hidden" name="organizacja" value={@switch_to} />
      <input type="hidden" name="cel" value={@switch_target} />
    </.form>
    """
  end

  # ── Card ─────────────────────────────────────────────────────────────

  defp card_for_step(%{step: :dolacz} = assigns) do
    ~H"""
    <%!-- Joining a team shows the company the invitation comes from, short of the stamps. --%>
    <.company_card
      id="company-card"
      name={@invite && @invite.organization_name}
      rows={invite_rows(@invite)}
      size={:compact}
    >
    </.company_card>
    """
  end

  defp card_for_step(assigns) do
    assigns = assign(assigns, :card_size, if(assigns.company, do: :full, else: :empty))

    ~H"""
    <.company_card
      id="company-card"
      name={@company && @company.name}
      rows={company_rows(@company, @step, @organization, @nip, @register_company)}
      size={@card_size}
    >
      <:stamps :let={card}>
        <%!-- The industry is stamped once confirmed, also for a company being edited. --%>
        <%= if @step == :branza and not is_nil(@industry) do %>
          <%!-- Not pressed yet: the stamp waits faint until the company is created. --%>
          <.stamp
            card={card}
            text={billing_stamp_text(@industry, @bills_hourly)}
            icon={billing_icon(@bills_hourly)}
            rotate={-9}
            preview
          />
        <% else %>
          <.stamp_slot label={gettext("Industry")} hint={gettext("step %{number}", number: 3)} />
        <% end %>
        <.stamp_slot label="KSeF" hint={gettext("step %{number}", number: 4)} />
        <.stamp_slot label={gettext("Bank")} hint={gettext("step %{number}", number: 5)} />
      </:stamps>
    </.company_card>
    """
  end

  # ── Step panels ──────────────────────────────────────────────────────

  defp step_panel(%{step: :start} = assigns) do
    ~H"""
    <div class="pt-[22px]">
      <h1 class="text-[42px]/[46.2px] font-semibold tracking-[-1.05px] text-grey-900 max-lg:text-[32px]/[36px] max-lg:tracking-[-0.6px]">
        <%= if @current_user.member do %>
          {gettext("Add another company.")}
        <% else %>
          {gettext("Welcome to Firmowid.")}
        <% end %>
      </h1>
      <p class="mt-4 text-base/[22px] text-grey-700">
        <%= if @connecting_client do %>
          {gettext(
            "Set up your company to use Firmowid in %{client}. Every step stamps the company card, and after five steps you will approve the connection and return to %{client}.",
            client: @connecting_client.name
          )}
        <% else %>
          <span class="max-lg:hidden">
            {gettext(
              "On the right you can see your company card, which will show the data you enter. Every step is another stamp. This is how you will prepare the company to issue invoices."
            )}
          </span>
          <span class="lg:hidden">
            {gettext(
              "At the bottom of the screen you can see your company card, which will show the data you enter. Every step is another stamp. This is how you will prepare the company to issue invoices."
            )}
          </span>
        <% end %>
      </p>
      <div class="mt-6 grid gap-6">
        <.choice
          id="choose-owner"
          patch={OrganizationNavigation.onboarding_path(:firma)}
          icon="building-2"
          title={gettext("I am setting up my company")}
          description={gettext("I run the company or handle its administration")}
          selected
        />
        <.choice
          id="choose-employee"
          patch={OrganizationNavigation.onboarding_path(:dolacz)}
          icon="users"
          title={gettext("I am joining a team")}
          description={gettext("I have an invite code from my employer")}
        />
      </div>
    </div>
    """
  end

  defp step_panel(%{step: :firma} = assigns) do
    # The company came from the register, so the notice says so while its details are being corrected.
    editing? = assigns.manual? and assigns.lookup == :found and not is_nil(assigns.company)

    assigns =
      assigns
      |> assign(:nip_error, assigns.errors[:nip])
      |> assign(:banner_editing?, editing?)

    ~H"""
    <div class="flex flex-col gap-4 pt-2">
      <.back_link path={back_path(:firma, @organization)} />
      <.form
        for={%{}}
        id="company-form"
        phx-change="company_changed"
        phx-submit="company_confirmed"
        class="flex flex-col gap-6"
      >
        <div class="flex flex-col gap-6">
          <div class="flex flex-col gap-4">
            <h1 class="text-[42px]/[48px] font-semibold tracking-[-1.05px] text-grey-900 max-lg:text-[32px]/[36px] max-lg:tracking-[-0.6px]">
              <%= if @organization do %>
                {gettext("Check the company details.")}
              <% else %>
                {gettext("Enter the NIP. We will find the rest.")}
              <% end %>
            </h1>
            <%!-- Editing a company already has its details, so there is nothing to promise about the register. --%>
            <p :if={is_nil(@organization)} class="text-base/[22px] text-grey-700">
              {gettext(
                "We will fetch the name, the address and the PKD from the register. The card will show what we found."
              )}
            </p>
          </div>

          <div class="flex flex-col gap-4">
            <.text_field
              id="company-nip"
              name="nip"
              value={@nip}
              label={gettext("Company NIP")}
              placeholder={gettext("e.g. 999 179 20 98")}
              inputmode="numeric"
              autocomplete="off"
              loading={@lookup == :loading}
              invalid={not is_nil(@nip_error)}
              error={if @banner_dismissed, do: @nip_error}
              describedby={(not is_nil(@nip_error) and not @banner_dismissed) && "banner-nip"}
            />

            <%!-- What the lookup found, or why it found nothing, as a notice above the details. --%>
            <.banner
              :if={not is_nil(@nip_error) and not @banner_dismissed}
              id="banner-nip"
              tone={:danger}
              body={@nip_error}
              dismiss="dismiss_banner"
            />
            <.banner
              :if={@lookup == :not_found and not @banner_dismissed}
              id="banner-not-found"
              tone={:danger}
              title={gettext("We did not find this NIP in the register.")}
              body={gettext("Check for a typo, or enter the company details below.")}
              dismiss="dismiss_banner"
            />
            <.banner
              :if={@lookup == :failed and not @banner_dismissed}
              id="banner-register"
              tone={:neutral}
              title={gettext("The register is not responding right now.")}
              body={gettext("Enter the company details below or try again in a moment.")}
              dismiss="dismiss_banner"
            />
            <.banner
              :if={@lookup == :found and not @manual?}
              tone={:success}
              body={
                gettext(
                  "We found %{company} in the register. Check the data on the card next to you.",
                  company: @company.name
                )
              }
              body_mobile={
                gettext("We found %{company} in the register. Check the data on the card.",
                  company: @company.name
                )
              }
              action={%{label: gettext("Edit"), click: "edit_manually"}}
            />
            <.banner
              :if={@banner_editing?}
              tone={:success}
              title={gettext("We found %{company} in the register.", company: @company.name)}
              body={gettext("Correct below what does not match. The card changes with the fields.")}
            />

            <.text_field
              :if={@manual? && @company}
              id="company-name"
              name="name"
              value={@company.name}
              label={gettext("Company name")}
              error={@errors[:name]}
            />
            <.text_field
              :if={@manual? && @company}
              id="company-address"
              name="address"
              value={@company.address}
              label={gettext("Registered office address")}
              placeholder={gettext("Street and number, postal code and city")}
              error={@errors[:address]}
            />
            <%!-- The owner's name belongs to their member, which the company details do not change. --%>
            <.text_field
              :if={is_nil(@organization)}
              id="owner-name"
              name="owner_name"
              value={@owner_name}
              label={gettext("Your first and last name")}
              placeholder={gettext("Jan Kowalski")}
              autocomplete="name"
              error={@errors[:owner_name]}
            />
            <%!-- The full name from the register stays on the invoices; this one is for the app. --%>
            <.text_field
              :if={@company}
              id="company-display-name"
              name="display_name"
              value={@display_name}
              label={gettext("Name in the app")}
              hint={gettext("Invoices keep the full name from the register.")}
            />
          </div>
        </div>

        <.primary_action
          id="confirm-company"
          label={(@company && gettext("This is my company")) || gettext("Next")}
          disabled={@lookup == :loading or is_nil(@company)}
          class="max-lg:hidden"
        />
      </.form>
    </div>
    """
  end

  defp step_panel(%{step: :branza} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4 pt-2">
      <.back_link path={back_path(:branza, @organization)} />
      <.form
        for={%{}}
        id="industry-form"
        phx-change="industry_changed"
        phx-submit={if @organization, do: "update", else: "create"}
        class="flex flex-col gap-6"
      >
        <div class="flex flex-col gap-6">
          <div class="flex flex-col gap-4">
            <h1 class="text-[42px]/[48px] font-semibold tracking-[-1.05px] text-grey-900 max-lg:text-[32px]/[36px] max-lg:tracking-[-0.6px]">
              {gettext("What does your company do?")}
            </h1>
            <p class="text-base/[22px] text-grey-700">
              {gettext(
                "Firmowid will adapt to your industry. You can change it later in the company settings."
              )}
            </p>
          </div>

          <fieldset class="flex flex-col gap-2">
            <legend class="sr-only">{gettext("Industry")}</legend>
            <.option
              :for={{label, industry} <- Industry.options()}
              name="industry"
              value={industry}
              checked={@industry == industry}
              title={label}
              icon={Industry.icon(industry)}
              description={Industry.description(industry)}
              note={
                @company.pkd && @company.suggested_industry == industry &&
                  gettext("matches PKD %{code}", code: @company.pkd)
              }
            />
          </fieldset>

          <fieldset class="flex flex-col">
            <legend class="mb-2 text-sm/[20px] text-grey-900">
              {gettext("Do you bill clients by the hour?")}
            </legend>
            <div class="grid gap-2 sm:grid-cols-2">
              <.option
                name="bills_hourly"
                value="true"
                checked={@bills_hourly == true}
                title={gettext("Yes, for hours")}
                description={gettext("We will turn on Czasośledź")}
              />
              <.option
                name="bills_hourly"
                value="false"
                checked={@bills_hourly == false}
                title={gettext("No")}
                description={gettext("A flat fee or goods")}
              />
            </div>
            <p class="mt-2 flex gap-1 px-1 text-sm/[20px] text-grey-600">
              <span aria-hidden="true">*</span>
              <span>{gettext("Czasośledź is our own tool for measuring time.")}</span>
            </p>
          </fieldset>

          <fieldset class="flex flex-col">
            <legend class="mb-2 text-sm/[20px] text-grey-900">{gettext("VAT")}</legend>
            <div class="grid h-9 grid-cols-2 gap-0.5 rounded border border-grey-200 bg-white">
              <label class="flex cursor-pointer items-center justify-center rounded-l-[2px] px-3 text-sm/[18px] font-medium text-grey-700 transition-colors hover:text-grey-900 has-checked:bg-grey-200 has-checked:text-grey-900 has-focus-visible:outline-2 has-focus-visible:-outline-offset-2 has-focus-visible:outline-grey-900">
                <input
                  type="radio"
                  name="vat_payer"
                  value="true"
                  checked={@vat_payer}
                  class="sr-only"
                />
                {gettext("Active VAT payer")}
              </label>
              <label class="flex cursor-pointer items-center justify-center px-3 text-sm/[18px] font-medium text-grey-700 transition-colors hover:text-grey-900 has-checked:rounded-none has-checked:rounded-r-[2px] has-checked:bg-grey-200 has-checked:text-grey-900 has-focus-visible:outline-2 has-focus-visible:-outline-offset-2 has-focus-visible:outline-grey-900">
                <input
                  type="radio"
                  name="vat_payer"
                  value="false"
                  checked={not @vat_payer}
                  class="sr-only"
                />
                {gettext("Exempt from VAT")}
              </label>
            </div>

            <div :if={not @vat_payer} class="mt-2 grid gap-4">
              <.input
                id="vat-exemption-type"
                type="select"
                name="vat_exemption_type"
                value={@vat_exemption_type}
                options={VatExemption.options()}
                label={gettext("VAT exemption")}
              />
              <.input
                :if={@vat_exemption_type == "other"}
                id="vat-exemption-basis"
                name="vat_exemption_basis"
                value={@vat_exemption_basis}
                label={gettext("Legal basis for the VAT exemption")}
              />
            </div>
          </fieldset>
        </div>

        <.banner
          :if={@create_errors != []}
          tone={:danger}
          title={
            if @organization do
              gettext("We could not save the company.")
            else
              gettext("We could not create the company.")
            end
          }
          body={Enum.join(@create_errors, " ")}
        />

        <.primary_action
          id="create-company"
          label={gettext("Stamp it")}
          disabled={is_nil(@industry) or is_nil(@bills_hourly) or not is_nil(@switch_to)}
          class="max-lg:hidden"
        />
      </.form>
    </div>
    """
  end

  defp step_panel(%{step: :dolacz} = assigns) do
    assigns =
      assigns
      |> assign(:code_error, first_error(assigns.join_form[:code].errors))
      |> assign(:person_name_error, first_error(assigns.join_form[:name].errors))

    ~H"""
    <div class="flex flex-col gap-6 pt-2">
      <.back_link path={back_path(:dolacz, @organization)} />
      <.form
        for={@join_form}
        id="join_form"
        phx-change="invite_changed"
        phx-submit="join"
        class="flex flex-col gap-6"
      >
        <div class="flex flex-col gap-4">
          <h1 class="text-[42px]/[48px] font-semibold tracking-[-1.05px] text-grey-900 max-lg:text-[32px]/[36px] max-lg:tracking-[-0.6px]">
            {gettext("Join your team.")}
          </h1>
          <p class="text-base/[22px] text-grey-700">
            {gettext(
              "Enter the code from the invitation you got from your employer. You will find it in the email from Firmowid."
            )}
          </p>
        </div>

        <div class="flex flex-col gap-4">
          <.text_field
            id="code"
            name={@join_form[:code].name}
            value={@join_form[:code].value}
            label={gettext("Invitation code")}
            autocomplete="off"
            invalid={not is_nil(@code_error)}
            error={if @banner_dismissed, do: @code_error}
            describedby={(not is_nil(@code_error) and not @banner_dismissed) && "banner-code"}
          />

          <.banner
            :if={not is_nil(@invite) and not @banner_dismissed}
            id="banner-invite"
            tone={:success}
            title={gettext("Invitation to %{company}", company: @invite.organization_name)}
            body={
              gettext(
                "You will join as an employee: you will see your time records, leave and business trips."
              )
            }
            dismiss="dismiss_banner"
          />
          <.banner
            :if={not is_nil(@code_error) and not @banner_dismissed}
            id="banner-code"
            tone={:danger}
            body={@code_error}
            dismiss="dismiss_banner"
          />

          <.text_field
            id="name"
            name={@join_form[:name].name}
            value={@join_form[:name].value}
            label={gettext("Full name")}
            autocomplete="name"
            error={@person_name_error}
          />
        </div>

        <.primary_action
          id="join-team"
          label={
            if @invite do
              gettext("Join %{company}",
                company: suggested_display_name(@invite.organization_name)
              )
            else
              gettext("Join the team")
            end
          }
          class="max-lg:hidden"
        />
      </.form>
    </div>
    """
  end

  # ── Bottom sheet (phones and tablets) ────────────────────────────────

  defp sheet_name(%{step: :dolacz} = assigns), do: assigns.invite && assigns.invite.organization_name

  defp sheet_name(assigns), do: assigns.company && assigns.company.name

  defp sheet_rows(%{step: :dolacz} = assigns), do: invite_rows(assigns.invite)

  defp sheet_rows(assigns) do
    company_rows(
      assigns.company,
      assigns.step,
      assigns.organization,
      assigns.nip,
      assigns.register_company
    )
  end

  defp sheet_register?(%{step: :dolacz}), do: false
  defp sheet_register?(assigns), do: not is_nil(assigns.company)

  # Corrections start manual editing, as the notice over the form does; only the
  # NIP step has fields to correct.
  defp sheet_edit(%{step: :firma, manual?: false, company: %{}}), do: "edit_manually"
  defp sheet_edit(_assigns), do: nil

  defp sheet_stamps(%{step: :dolacz}), do: []

  defp sheet_stamps(assigns) do
    billing =
      if assigns.step == :branza and not is_nil(assigns.industry) do
        %{
          kind: :billing,
          state: :preview,
          text: billing_stamp_text(assigns.industry, assigns.bills_hourly),
          icon: billing_icon(assigns.bills_hourly),
          rotate: -9,
          label: gettext("Industry"),
          hint: gettext("step %{number}", number: 3)
        }
      else
        %{
          kind: :billing,
          state: :waiting,
          rotate: -4,
          label: gettext("Industry"),
          hint: gettext("step %{number}", number: 3)
        }
      end

    [
      billing,
      %{
        kind: :ksef,
        state: :waiting,
        rotate: 3,
        label: "KSeF",
        hint: gettext("step %{number}", number: 4)
      },
      %{
        kind: :bank,
        state: :waiting,
        rotate: -5,
        label: gettext("Bank"),
        hint: gettext("step %{number}", number: 5)
      }
    ]
  end

  attr :suffix, :string, required: true

  defp sheet_action(%{step: :firma} = assigns) do
    ~H"""
    <.primary_action
      id={"mobile-confirm-company" <> @suffix}
      form="company-form"
      size={:large}
      label={(@company && gettext("This is my company")) || gettext("Next")}
      disabled={@lookup == :loading or is_nil(@company)}
    />
    """
  end

  defp sheet_action(%{step: :branza} = assigns) do
    ~H"""
    <.primary_action
      id={"mobile-create-company" <> @suffix}
      form="industry-form"
      size={:large}
      label={gettext("Stamp it")}
      disabled={is_nil(@industry) or is_nil(@bills_hourly) or not is_nil(@switch_to)}
    />
    """
  end

  defp sheet_action(%{step: :dolacz} = assigns) do
    assigns =
      assign(
        assigns,
        :join_label,
        if assigns.invite do
          gettext("Join %{company}",
            company: suggested_display_name(assigns.invite.organization_name)
          )
        else
          gettext("Join the team")
        end
      )

    ~H"""
    <.primary_action
      id={"mobile-join-team" <> @suffix}
      form="join_form"
      size={:large}
      label={@join_label}
    />
    """
  end

  # A step without one main action keeps the sheet without a button.
  defp sheet_action(_assigns) do
    assigns = %{}
    ~H|<span class="hidden"></span>|
  end

  # ── Building blocks ──────────────────────────────────────────────────

  # The first step has nothing before it: the slot stays empty, and a person who
  # already has a company leaves through the exit link in the header's corner.
  defp back_path(:start, _organization), do: nil
  defp back_path(:branza, _organization), do: OrganizationNavigation.onboarding_path(:firma)
  # The company being edited exists already, so there is no path to choose any more.
  defp back_path(:firma, %Organization{}), do: nil
  defp back_path(_firma_or_dolacz, _organization), do: OrganizationNavigation.onboarding_path()

  defp step_number(:start), do: 1
  defp step_number(:firma), do: 2
  defp step_number(:branza), do: 3
  defp step_number(:dolacz), do: nil

  attr :path, :string, default: nil

  defp back_link(assigns) do
    ~H"""
    <.link
      :if={@path}
      id="onboarding-back"
      kind="unstyled"
      patch={@path}
      class="flex w-fit items-center gap-1 rounded text-sm/[18px] font-medium text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-900 max-lg:hidden"
    >
      <Lucideicons.chevron_left class="size-4" aria-hidden="true" />
      <span>{gettext("Back")}</span>
    </.link>
    """
  end

  attr :id, :string, required: true
  attr :patch, :string, required: true
  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :selected, :boolean, default: false, doc: "marks the path the person is on"

  defp choice(assigns) do
    ~H"""
    <.link
      id={@id}
      kind="unstyled"
      patch={@patch}
      class={[
        "group flex items-center gap-4 rounded border-2 bg-white px-6 py-8 transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-900",
        if(@selected, do: "border-teal-400", else: "border-grey-200 hover:border-teal-400")
      ]}
    >
      <span class="grid size-11 shrink-0 place-items-center rounded bg-grey-100 text-grey-900">
        <Lucideicons.render! name={@icon} class="size-5" aria-hidden="true" />
      </span>
      <span class="flex min-w-0 flex-1 flex-col">
        <span class="block text-lg/[28px] font-semibold text-grey-900">{@title}</span>
        <span class="block text-sm/[22px] text-grey-600">{@description}</span>
      </span>
    </.link>
    """
  end

  attr :name, :string, required: true
  attr :value, :string, required: true
  attr :checked, :boolean, required: true
  attr :title, :string, required: true
  attr :icon, :string, default: nil, doc: "a Lucide icon name shown before the text"
  attr :description, :string, required: true
  attr :note, :any, default: nil, doc: "a short remark under the description"

  defp option(assigns) do
    ~H"""
    <label class={[
      "flex cursor-pointer items-start gap-3 rounded border-2 bg-white p-4 transition-colors has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-grey-900",
      if(@checked, do: "border-teal-400", else: "border-grey-200 hover:border-grey-300")
    ]}>
      <input type="radio" name={@name} value={@value} checked={@checked} class="sr-only" />
      <span
        :if={@icon}
        class="grid size-9 shrink-0 place-items-center rounded bg-grey-100 text-grey-900"
      >
        <Lucideicons.render! name={@icon} class="size-5" aria-hidden="true" />
      </span>
      <span class="flex min-w-0 flex-1 flex-col gap-0.5">
        <span class="text-base/[24px] font-medium text-grey-900">{@title}</span>
        <span class="text-sm/[20px] text-grey-600">{@description}</span>
        <span :if={@note} class="text-xs font-medium text-moss-700">{@note}</span>
      </span>
    </label>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :disabled, :boolean, default: false
  attr :class, :any, default: nil

  attr :form, :string,
    default: nil,
    doc: "the form a button outside it submits, as the sheet's button does"

  attr :size, :atom,
    default: :regular,
    values: [:regular, :large],
    doc: "the step button in the page, or the taller one of the bottom sheet"

  defp primary_action(assigns) do
    ~H"""
    <.button
      id={@id}
      type="submit"
      variant="unstyled"
      form={@form}
      disabled={@disabled}
      class={[
        "flex w-full items-center justify-center rounded bg-black font-medium text-white transition-[color,background-color,scale] duration-150 ease-out hover:bg-grey-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-grey-900 active:scale-97 disabled:cursor-not-allowed disabled:bg-grey-800 disabled:text-grey-400 phx-submit-loading:opacity-75",
        @size == :large && "h-12 gap-2 px-3 text-base",
        @size == :regular && "h-9 gap-1.5 px-2.5 text-base/[21px]",
        @class
      ]}
    >
      <span>{@label}</span>
      <Lucideicons.chevron_right :if={not @disabled} class="size-5" aria-hidden="true" />
    </.button>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, default: nil
  attr :type, :string, default: "text"
  attr :placeholder, :string, default: nil
  attr :error, :string, default: nil

  attr :invalid, :boolean,
    default: false,
    doc: "marks the field as wrong while its message sits elsewhere"

  attr :describedby, :string, default: nil, doc: "the id of the notice that explains the error"
  attr :hint, :string, default: nil, doc: "a short remark under the field"
  attr :autocomplete, :string, default: "off"
  attr :inputmode, :string, default: nil
  attr :loading, :boolean, default: false

  defp text_field(assigns) do
    ~H"""
    <div class="flex flex-col gap-1.5">
      <label for={@id} class="text-sm/[19px] text-grey-700">{@label}</label>
      <div class="relative">
        <input
          id={@id}
          name={@name}
          type={@type}
          value={@value}
          placeholder={@placeholder}
          autocomplete={@autocomplete}
          inputmode={@inputmode}
          aria-invalid={to_string(@invalid or not is_nil(@error))}
          aria-describedby={@describedby}
          phx-debounce="300"
          class={[
            "h-[34px] w-full rounded border bg-white px-3 py-1.5 text-base/[22px] text-grey-900 placeholder:text-grey-500 focus:border-grey-700 focus:ring-0 focus:outline-none",
            if(@invalid or @error, do: "border-brick-700", else: "border-grey-200")
          ]}
        />
        <span :if={@loading} class="absolute inset-y-0 right-3 flex items-center" aria-hidden="true">
          <span class="size-3.5 rounded-full border-2 border-moss-200 border-t-moss-700 motion-safe:animate-spin"></span>
        </span>
      </div>
      <p :if={@error} class="text-xs/[18px] text-brick-700">{@error}</p>
      <p :if={@hint && is_nil(@error)} class="text-xs/[18px] text-grey-600">{@hint}</p>
    </div>
    """
  end

  attr :id, :string, default: nil
  attr :tone, :atom, default: :neutral, values: [:success, :danger, :neutral]
  attr :title, :string, default: nil
  attr :body, :string, default: nil

  attr :body_mobile, :string,
    default: nil,
    doc: "the body on phones and tablets, where the card is a sheet below instead of beside"

  attr :action, :map,
    default: nil,
    doc: "a text action at the end: `%{label:, click:}` with the event it sends"

  attr :dismiss, :string,
    default: nil,
    doc: "the event of the close button; without it the notice cannot be closed"

  attr :class, :any, default: nil

  defp banner(assigns) do
    ~H"""
    <div
      id={@id}
      role={if @tone == :danger, do: "alert", else: "status"}
      class={[
        "flex items-start gap-3 rounded border border-grey-700/10 px-4 text-sm/[19px] shadow-[0_1px_6px_rgba(0,0,0,0.02)] motion-safe:animate-banner-in motion-reduce:animate-fade-in",
        if(@title, do: "py-4", else: "min-h-13 py-3"),
        if(@tone == :success, do: "bg-moss-200 text-moss-700"),
        if(@tone == :danger, do: "bg-brick-200 text-brick-700"),
        if(@tone == :neutral, do: "bg-white text-grey-900"),
        @class
      ]}
    >
      <Lucideicons.circle_check
        :if={@tone == :success}
        class={["size-4 shrink-0", if(@title, do: "mt-0.5", else: "self-center")]}
        aria-hidden="true"
      />
      <Lucideicons.circle_alert
        :if={@tone == :danger}
        class={["size-4 shrink-0", if(@title, do: "mt-0.5", else: "self-center")]}
        aria-hidden="true"
      />
      <Lucideicons.info
        :if={@tone == :neutral}
        class={["size-4 shrink-0", if(@title, do: "mt-0.5", else: "self-center")]}
        aria-hidden="true"
      />
      <div class="flex min-w-0 flex-1 flex-col gap-1">
        <p :if={@title} class="text-sm/[18px] font-medium">{@title}</p>
        <p :if={@body_mobile}>
          <span class="lg:hidden">{@body_mobile}</span>
          <span class="hidden lg:inline">{@body}</span>
        </p>
        <p :if={@body && is_nil(@body_mobile)}>{@body}</p>
      </div>
      <.button
        :if={@action}
        variant="unstyled"
        type="button"
        phx-click={@action.click}
        class="shrink-0 self-center rounded text-sm/[18px] font-medium text-grey-700 transition-opacity hover:opacity-70 focus-visible:outline-2 focus-visible:outline-offset-2"
      >
        {@action.label}
      </.button>
      <.button
        :if={@dismiss}
        variant="unstyled"
        type="button"
        phx-click={dismiss_banner(@id, @dismiss)}
        aria-label={gettext("Close")}
        class={[
          "grid size-5 shrink-0 place-items-center rounded text-current transition-opacity hover:opacity-70 focus-visible:outline-2 focus-visible:outline-offset-2",
          if(@title, do: "mt-0.5", else: "self-center")
        ]}
      >
        <Lucideicons.x class="size-4" aria-hidden="true" />
      </.button>
    </div>
    """
  end

  # The notice fades where it stands before the server takes it out, so the fields
  # under it do not jump the moment the person closes it.
  defp dismiss_banner(nil, event), do: JS.push(event)

  defp dismiss_banner(id, event) do
    [
      to: "##{id}",
      time: 100,
      transition: {"transition-opacity ease-out duration-100", "opacity-100", "opacity-0"}
    ]
    |> JS.hide()
    |> JS.push(event)
  end

  # Ash reports some messages untranslated (gettext_noop), so the boundary translates them.
  defp first_error([]), do: nil
  defp first_error([error | _rest]), do: translate_error(error)

  # ── Params and lifecycle ─────────────────────────────────────────────

  @impl true
  def mount(_params, session, socket) do
    socket = assign(socket, :connecting_client, PendingAuthorization.client(session))
    user = socket.assigns.current_user
    # A user adding another company is prefilled with the name they use in the current one.
    name = if user.member, do: user.member.name, else: ""

    organization = organization_in_onboarding(socket.assigns)

    {:ok,
     socket
     |> assign(
       # The wizard is a page of its own, without the app navigation.
       focused: true,
       no_padding: true,
       organization: organization,
       # Until the first steps are done every page leads back to them, so the way out is logging out.
       exit_path:
         if(user.member && is_nil(organization),
           do: UserAuth.signed_in_path_for_user(user, user.member.organization_id)
         ),
       page_title: gettext("Set up your company"),
       switch_to: nil,
       switch_target: nil,
       nip: "",
       lookup: :idle,
       company: nil,
       # The register's answer, kept so the card can mark the rows still unchanged.
       register_company: nil,
       manual?: false,
       owner_name: name,
       display_name: "",
       errors: %{},
       banner_dismissed: false,
       industry: nil,
       bills_hourly: nil,
       vat_payer: true,
       vat_exemption_type: nil,
       vat_exemption_basis: nil,
       create_errors: [],
       invite: nil,
       join_form: to_form(%{"name" => name, "code" => ""})
     )
     |> assign_organization(organization)
     |> guard_organization(organization)}
  end

  # The admin of a company still before its first steps is setting that company up,
  # so coming back here edits it. A member of a working company adds another one.
  defp organization_in_onboarding(%{current_user: user, current_org: organization}) do
    if UserAuth.first_steps_pending?(user, organization), do: organization
  end

  defp organization_in_onboarding(_no_organization), do: nil

  # Editing the company acts on it, so every event checks the admin still belongs to it.
  defp guard_organization(socket, nil), do: socket

  defp guard_organization(socket, _organization), do: RequireOrganization.attach_access_hook(socket, :ash_scope)

  defp assign_organization(socket, nil), do: socket

  defp assign_organization(socket, organization) do
    assign(socket,
      nip: organization.nip,
      company: %{
        blank_company(organization.nip)
        | name: organization.name,
          address: organization.address,
          vat_payer?: organization.is_vat_payer
      },
      manual?: true,
      display_name: organization.display_name,
      industry: organization.industry,
      bills_hourly: organization.bills_hourly,
      vat_payer: organization.is_vat_payer,
      vat_exemption_type: organization.vat_exemption_type && Atom.to_string(organization.vat_exemption_type),
      vat_exemption_basis: organization.vat_exemption_basis
    )
  end

  @impl true
  def handle_params(params, _uri, socket) do
    case {params["krok"], socket.assigns.company} do
      {krok, _company}
      when krok not in ["firma", "branza"] and not is_nil(socket.assigns.organization) ->
        {:noreply, push_patch(socket, to: OrganizationNavigation.onboarding_path(:firma), replace: true)}

      {"firma", _company} ->
        {:noreply, assign(socket, :step, :firma)}

      {"branza", nil} ->
        {
          :noreply,
          push_patch(socket, to: OrganizationNavigation.onboarding_path(:firma), replace: true)
        }

      {"branza", _company} ->
        {:noreply, assign(socket, :step, :branza)}

      {"dolacz", _company} ->
        {:noreply, assign(socket, :step, :dolacz)}

      _start ->
        {:noreply, assign(socket, :step, :start)}
    end
  end

  # ── NIP and company details ──────────────────────────────────────────

  @impl true
  def handle_event("company_changed", params, socket) do
    nip = Nip.normalize_digits(params["nip"] || "")

    socket =
      socket
      |> assign(
        nip: params["nip"],
        owner_name: params["owner_name"] || socket.assigns.owner_name,
        display_name: params["display_name"] || socket.assigns.display_name,
        banner_dismissed: false
      )
      |> update_manual_details(params)

    {:noreply, maybe_look_up(socket, nip)}
  end

  def handle_event("edit_manually", _params, socket) do
    {:noreply, assign(socket, manual?: true, banner_dismissed: false)}
  end

  def handle_event("dismiss_banner", _params, socket) do
    {:noreply, assign(socket, :banner_dismissed, true)}
  end

  def handle_event("company_confirmed", params, socket) do
    socket =
      socket
      |> assign(
        owner_name: params["owner_name"] || socket.assigns.owner_name,
        display_name: params["display_name"] || socket.assigns.display_name,
        banner_dismissed: false
      )
      |> update_manual_details(params)

    errors = company_errors(socket.assigns)

    if errors == %{} do
      {:noreply,
       socket
       |> assign(errors: %{})
       |> assign_industry_defaults()
       |> push_patch(to: OrganizationNavigation.onboarding_path(:branza))}
    else
      {:noreply, assign(socket, :errors, errors)}
    end
  end

  # ── Industry, billing and VAT ────────────────────────────────────────

  def handle_event("industry_changed", params, socket) do
    {:noreply, assign_industry_params(socket, params)}
  end

  def handle_event("create", params, socket) do
    socket = assign_industry_params(socket, params)

    attrs =
      Map.merge(organization_attrs(socket.assigns), %{
        # The owner goes on to the first steps, which every page leads back to until done.
        start_onboarding: true,
        owner_name: String.trim(socket.assigns.owner_name)
      })

    case Core.create_organization(attrs, actor: socket.assigns.current_user) do
      {:ok, organization} ->
        {:noreply,
         assign(socket,
           switch_to: organization.id,
           switch_target: OrganizationNavigation.first_steps_target()
         )}

      {:error, %Invalid{} = error} ->
        {:noreply, assign(socket, :create_errors, Enum.map(error.errors, &Exception.message/1))}
    end
  end

  def handle_event("update", params, socket) do
    socket = assign_industry_params(socket, params)
    %{organization: organization, ash_scope: scope} = socket.assigns

    case Core.update_basic_info(organization, organization_attrs(socket.assigns), scope: scope) do
      {:ok, _organization} ->
        {:noreply, redirect(socket, to: OrganizationNavigation.first_steps_path(:ksef))}

      {:error, %Invalid{} = error} ->
        {:noreply, assign(socket, :create_errors, Enum.map(error.errors, &Exception.message/1))}
    end
  end

  # ── Joining with an invite code ──────────────────────────────────────

  def handle_event("invite_changed", %{"code" => code, "name" => name}, socket) do
    {:noreply,
     assign(socket,
       join_form: to_form(%{"name" => name, "code" => code}),
       invite: find_invite(code, socket.assigns.current_user),
       banner_dismissed: false
     )}
  end

  def handle_event("join", %{"code" => invite_code, "name" => name}, socket) do
    join(invite_code, name, socket)
  end

  @impl true
  # The NIP was shortened or broken while the lookup ran, so its result no longer applies.
  def handle_async(:look_up, _result, %{assigns: %{lookup: lookup}} = socket) when lookup != :loading do
    {:noreply, socket}
  end

  def handle_async(:look_up, {:ok, {:ok, nil}}, socket) do
    {:noreply,
     assign(socket,
       lookup: :not_found,
       manual?: true,
       company: blank_company(socket.assigns.nip),
       register_company: nil
     )}
  end

  def handle_async(:look_up, {:ok, {:ok, found}}, socket) do
    company = %{
      nip: found.nip,
      name: found.name,
      address: found.address,
      pkd: found.pkd,
      pkd_name: found.pkd_name,
      suggested_industry: found.industry,
      vat_payer?: found.vat_payer?
    }

    {:noreply,
     assign(socket,
       lookup: :found,
       manual?: false,
       company: company,
       register_company: company,
       display_name: suggested_display_name(found.name),
       errors: %{}
     )}
  end

  # The lookup only saves typing: when the white list is unreachable, the owner enters the details.
  # A crashed lookup is reported by the crash itself; a register's refusal only here.
  def handle_async(:look_up, failed, socket) do
    with {:ok, {:error, reason}} <- failed, do: Degradation.report(reason, :company_lookup)

    {:noreply,
     assign(socket,
       lookup: :failed,
       manual?: true,
       company: blank_company(socket.assigns.nip),
       register_company: nil
     )}
  end

  defp maybe_look_up(socket, nip) do
    looked_up = socket.assigns.company && socket.assigns.company.nip

    cond do
      String.length(nip) < 10 ->
        assign(socket,
          lookup: :idle,
          company: nil,
          manual?: false,
          errors: Map.delete(socket.assigns.errors, :nip)
        )

      not Nip.valid?(nip) ->
        assign(socket,
          lookup: :idle,
          company: nil,
          manual?: false,
          errors: %{nip: gettext("This NIP has a wrong check digit. Check for a typo.")}
        )

      nip == looked_up ->
        socket

      true ->
        user = socket.assigns.current_user

        socket
        |> assign(lookup: :loading, company: nil, register_company: nil, errors: %{})
        |> start_async(:look_up, fn -> Core.look_up_company(nip, actor: user) end)
    end
  end

  defp organization_attrs(assigns) do
    %{
      name: assigns.company.name,
      nip: Nip.normalize_digits(assigns.company.nip),
      address: assigns.company.address,
      display_name: assigns.display_name,
      industry: assigns.industry,
      bills_hourly: assigns.bills_hourly,
      is_vat_payer: assigns.vat_payer,
      vat_exemption_type: assigns.vat_exemption_type,
      vat_exemption_basis: assigns.vat_exemption_basis
    }
  end

  defp update_manual_details(%{assigns: %{manual?: true, company: %{} = company}} = socket, params) do
    company = %{
      company
      | name: params["name"] || company.name,
        address: params["address"] || company.address
    }

    assign(socket, :company, company)
  end

  defp update_manual_details(socket, _params), do: socket

  defp company_errors(%{company: company, owner_name: owner_name, nip: nip, organization: organization}) do
    []
    |> add_error(
      :nip,
      not Nip.valid?(Nip.normalize_digits(nip || "")),
      gettext("Enter a valid NIP.")
    )
    |> add_error(
      :name,
      is_nil(company) or blank?(company.name),
      gettext("Enter the company name.")
    )
    |> add_error(
      :address,
      is_nil(company) or blank?(company.address),
      gettext("Enter the business address.")
    )
    # Only a new company asks for the owner's name; editing one does not show the field.
    |> add_error(
      :owner_name,
      is_nil(organization) and blank?(owner_name),
      gettext("Enter your full name.")
    )
    |> Map.new()
  end

  defp add_error(errors, field, true, message), do: [{field, message} | errors]
  defp add_error(errors, _field, false, _message), do: errors

  defp blank?(value), do: is_nil(value) or String.trim(value) == ""

  defp blank_company(nip) do
    %{
      nip: Nip.normalize_digits(nip || ""),
      name: nil,
      address: nil,
      pkd: nil,
      pkd_name: nil,
      suggested_industry: nil,
      vat_payer?: true
    }
  end

  # The PKD suggests the industry, the industry suggests hourly billing, and the
  # white list knows the VAT status; the owner can change each of them.
  defp assign_industry_defaults(%{assigns: %{industry: nil, company: company}} = socket) do
    industry = company.suggested_industry || :services

    assign(socket,
      industry: industry,
      bills_hourly: industry == :services,
      vat_payer: company.vat_payer?
    )
  end

  defp assign_industry_defaults(socket), do: socket

  defp assign_industry_params(socket, params) do
    exemption = if params["vat_payer"] == "false", do: params["vat_exemption_type"] || "art_113"

    assign(socket,
      industry: parse_industry(params["industry"]) || socket.assigns.industry,
      bills_hourly: parse_boolean(params["bills_hourly"], socket.assigns.bills_hourly),
      vat_payer: parse_boolean(params["vat_payer"], socket.assigns.vat_payer),
      vat_exemption_type: exemption,
      vat_exemption_basis: params["vat_exemption_basis"]
    )
  end

  defp parse_industry(value), do: Enum.find(IndustryTemplate.industries(), &(Atom.to_string(&1) == value))

  defp parse_boolean("true", _default), do: true
  defp parse_boolean("false", _default), do: false
  defp parse_boolean(_value, default), do: default

  # ── Card content ─────────────────────────────────────────────────────

  defp company_rows(nil, _step, _organization, nip, _register) do
    [
      # The NIP is shown as it is typed, so the card answers every look at it.
      %{label: "NIP", value: format_nip_typed(Nip.normalize_digits(nip || ""))},
      %{label: gettext("Address"), value: nil},
      %{label: "PKD", value: nil},
      %{label: "VAT", value: nil}
    ]
  end

  defp company_rows(company, step, organization, _nip, register) do
    # The card of the first steps keeps the mark, as it did before the redesign.
    fresh? = step == :firma

    rows = [
      %{
        label: "NIP",
        value: format_nip(Nip.normalize_digits(company.nip)),
        fresh: fresh? and register_matches?(register, Nip.normalize_digits(company.nip), & &1.nip)
      },
      %{
        label: gettext("Address"),
        value: company.address,
        fresh: fresh? and register_matches?(register, company.address, & &1.address)
      },
      %{
        label: "PKD",
        value: company.pkd && "#{company.pkd} #{company.pkd_name}",
        fresh: fresh? and register_matches?(register, company.pkd, & &1.pkd)
      },
      %{
        label: "VAT",
        value: vat_label(company.vat_payer?),
        fresh: fresh? and register_matches?(register, company.vat_payer?, & &1.vat_payer?)
      }
    ]

    card_rows(rows, register, organization)
  end

  # The register answered, so the card shows every row it filled in, also VAT without a PKD.
  defp card_rows(rows, register, _organization) when not is_nil(register),
    do: Enum.reject(rows, &(&1.label == "PKD" and is_nil(&1.value)))

  # The company being edited keeps the rows it has, as on the first steps.
  defp card_rows(rows, nil, organization) when not is_nil(organization), do: Enum.reject(rows, &(&1.label == "PKD"))

  # Entered by hand: there is no activity or VAT status to show beside the NIP and the address.
  defp card_rows(rows, nil, nil), do: Enum.take(rows, 2)

  # A row keeps the highlighter of the register until its value is changed by hand.
  defp register_matches?(nil, _value, _field), do: false
  defp register_matches?(_register, nil, _field), do: false
  defp register_matches?(register, value, field), do: value == field.(register)

  # Before the code is typed the card shows what the invitation will fill in, as on the card of the company.
  defp invite_rows(nil) do
    [
      %{label: gettext("Role"), value: nil},
      %{label: gettext("Code valid until"), value: nil}
    ]
  end

  defp invite_rows(invite) do
    [
      %{label: gettext("Role"), value: Firmowid.Core.UserRole.label(invite.role)},
      %{
        label: gettext("Code valid until"),
        value: Calendar.strftime(invite.expires_at, "%d.%m.%Y")
      }
    ]
  end

  defp vat_label(true), do: gettext("Active VAT payer")
  defp vat_label(false), do: gettext("Exempt from VAT")

  # ── Invites ──────────────────────────────────────────────────────────

  defp find_invite(code, user) do
    case String.trim(code || "") do
      "" ->
        nil

      code ->
        %{invite_code: code}
        |> Core.query_to_read_invite_by_code(actor: user)
        |> Ash.read_one!(actor: user, load: [:organization_name])
    end
  end

  defp join(invite_code, name, socket) do
    user = socket.assigns.current_user
    Logger.metadata(user_id: user.id)

    case find_invite(invite_code, user) do
      nil ->
        join_form =
          to_form(%{"name" => name, "code" => invite_code},
            errors: [
              code: {gettext("This code is invalid or has expired. Ask your employer for a new invitation."), []}
            ]
          )

        {:noreply, assign(socket, join_form: join_form, banner_dismissed: false)}

      invite ->
        consume_invite(invite, invite_code, name, socket)
    end
  end

  defp consume_invite(invite, invite_code, name, socket) do
    user = socket.assigns.current_user
    Logger.metadata(user_id: user.id, organization_id: invite.organization_id)

    case Core.consume_invite(invite, %{name: name}, tenant: invite.organization_id, actor: user) do
      {:ok, invite} ->
        {:noreply, assign(socket, :switch_to, invite.organization_id)}

      {:error,
       %Invalid{
         errors: [%Ash.Error.Changes.InvalidChanges{fields: [:organization_id], message: message}]
       }} ->
        join_form =
          to_form(%{"name" => name, "code" => invite_code}, errors: [code: {message, []}])

        {:noreply, assign(socket, join_form: join_form, banner_dismissed: false)}

      {:error, %Invalid{errors: [%Ash.Error.Changes.Required{field: :name}]}} ->
        join_form =
          to_form(%{"name" => name, "code" => invite_code},
            errors: [name: {gettext("Enter your full name."), []}]
          )

        {:noreply, assign(socket, join_form: join_form, banner_dismissed: false)}

      {:error, %Forbidden{}} ->
        join_form =
          to_form(%{"name" => name, "code" => invite_code},
            errors: [
              code: {gettext("Not available while you are using the app as a customer."), []}
            ]
          )

        {:noreply, assign(socket, join_form: join_form, banner_dismissed: false)}

      {:error, error} ->
        raise error
    end
  end
end
