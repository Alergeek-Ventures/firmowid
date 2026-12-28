defmodule FirmowidWeb.Organization.Views.FirstSteps do
  @moduledoc """
  First steps of a just created company: connecting KSeF and the bank, then
  inviting the team.

  The company card shows a stamp per step, read from the data: the industry stamp
  from the organization, the KSeF stamp from the credential and the invoices it
  fetched, the bank stamp from the connected accounts. KSeF and the bank finish
  in the background, so the card follows their PubSub events and the owner can
  move on before they finish.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.AuthPage, only: [auth_field: 1]
  import FirmowidWeb.Auth.Components.ClientLogo, only: [client_logo: 1]
  import FirmowidWeb.Organization.Components.BankCard
  import FirmowidWeb.Organization.Components.CompanyCard
  import FirmowidWeb.Organization.Components.MobileCardSheet
  import FirmowidWeb.Organization.Components.OnboardingHeader
  import FirmowidWeb.Organization.Components.OnboardingStep
  import Phoenix.Component, except: [link: 1]

  alias Ash.Notifier.Notification
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Degradation
  alias Firmowid.Finances
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias FirmowidUI.Ksef.Connection
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.BankSync.Utilities.ConnectionError
  alias FirmowidWeb.Billing.Utilities.Worksheet
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Inbox.Utilities.Navigation, as: InboxNavigation
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Infrastructure.Utilities.PosthogBusinessEvents
  alias FirmowidWeb.Organization.Utilities.Navigation, as: OrganizationNavigation
  alias Phoenix.Socket.Broadcast

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  # KSeF reports no event when a fetch ends, so the page asks while one runs.
  @fetch_check_ms 3_000
  @connecting ~w(authenticating authenticating_epuap preparing_enrollment wait_for_certificate)a

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen w-full bg-grey-100">
      <.onboarding_header
        exit_path={@exit_path}
        step={step_number(@step)}
        back={header_back(@step)}
        connecting_client={@connecting_client}
      />
      <div class="mx-auto flex w-full max-w-360 flex-col gap-8 pt-8 pb-[max(220px,calc(188px+var(--cookie-banner-h,0px)))] max-lg:pt-6 lg:pb-12">
        <div class="flex w-full flex-col gap-10 px-4 sm:px-8 lg:mx-0 lg:max-w-none lg:flex-row lg:items-start lg:justify-between lg:gap-(--onboarding-column-gap) lg:pr-(--onboarding-gutter-right) lg:pl-(--onboarding-gutter-left)">
          <section class={form_column_styles(@step)} aria-live="polite">
            <.back_link :if={@step != :gotowe} step={@step} />
            <.onboarding_step id={"step-#{@step}"}>
              <.step_panel {assigns} />
            </.onboarding_step>
          </section>
          <div class="mx-auto hidden w-full max-w-[640px] lg:sticky lg:top-[calc(var(--onboarding-header-h)+2rem)] lg:mx-0 lg:block lg:w-auto lg:max-w-[640px] lg:min-w-0 lg:flex-1">
            <.company_card id="company-card" name={@current_org.name} rows={rows(@current_org)}>
              <:stamps :let={card}>
                <.stamp
                  card={card}
                  text={industry_stamp_text(@current_org.industry)}
                  icon={:receipt}
                  rotate={-9}
                />
                <%= case ksef_stamp(assigns) do %>
                  <% :done -> %>
                    <.done_stamp
                      card={card}
                      label="KSeF"
                      rotate={-5}
                      pressed={:ksef not in @stamped_on_arrival}
                    />
                  <% :connecting -> %>
                    <.stamp_slot label="KSeF" hint={gettext("connecting")} state={:active} />
                  <% :active -> %>
                    <%!-- The stamp this step earns, faint until KSeF is connected. --%>
                    <.done_stamp card={card} label="KSeF" rotate={-5} preview />
                  <% :waiting -> %>
                    <.stamp_slot label="KSeF" hint={gettext("step %{number}", number: 4)} />
                <% end %>
                <%= case bank_stamp(assigns) do %>
                  <% :done -> %>
                    <.done_stamp
                      card={card}
                      label={gettext("Bank")}
                      rotate={3}
                      pressed={:bank not in @stamped_on_arrival}
                    />
                  <% :pending -> %>
                    <.stamp_slot
                      label={gettext("Bank")}
                      hint={gettext("connecting")}
                      state={:pending}
                    />
                  <% :active -> %>
                    <%!-- The stamp this step earns, faint until the bank answers. --%>
                    <.done_stamp card={card} label={gettext("Bank")} rotate={3} preview />
                  <% :waiting -> %>
                    <.stamp_slot label={gettext("Bank")} hint={gettext("step %{number}", number: 5)} />
                <% end %>
              </:stamps>
            </.company_card>
          </div>
        </div>
      </div>

      <.mobile_card_sheet
        name={@current_org.name}
        rows={rows(@current_org)}
        stamps={sheet_stamps(assigns)}
      >
        <:action :let={suffix}>
          <.sheet_action {assigns} suffix={suffix} />
        </:action>
      </.mobile_card_sheet>
    </div>
    """
  end

  # ── Step panels ──────────────────────────────────────────────────────

  defp step_panel(%{step: :ksef} = assigns) do
    assigns = assign(assigns, :ksef_connecting, assigns.ksef_auth_status in @connecting)

    ~H"""
    <div class="flex w-full flex-col gap-6">
      <%= cond do %>
        <% @ksef_auth_status in [:working, :refreshing] -> %>
          <div class="flex flex-col gap-4">
            <h1 class={heading_styles()}>{gettext("KSeF is connected.")}</h1>
            <p class={lead_styles()}>
              {gettext("Cost and sales invoices from the last 30 days arrive by themselves.")}
            </p>
          </div>
          <.fetch_progress
            :if={@ksef_auth_status == :working}
            fetching?={@ksef_fetching?}
            invoices={@invoice_count}
          />
          <.ksef_connection_details
            :if={@ksef_credential}
            ksef_credential={@ksef_credential}
            ksef_auth_status={@ksef_auth_status}
          />
          <.primary_action
            id="ksef-next"
            patch={OrganizationNavigation.first_steps_path(:bank)}
            title={gettext("Next: connect the bank")}
            hint={
              (@ksef_fetching? && gettext("Fetching continues in the background")) ||
                gettext("Step %{number} of %{total}", number: 5, total: 5)
            }
            class="max-lg:hidden"
          />
        <% @ksef_connecting -> %>
          <%!-- Connecting finishes in the background, so the page offers the bank step right away. --%>
          <div class="flex flex-col gap-4">
            <h1 class={heading_styles()}>{gettext("Connecting to KSeF.")}</h1>
            <p class={lead_styles()}>
              {gettext(
                "You do not have to wait. Go on to the bank, and the stamp will appear by itself once the invoices arrive."
              )}
            </p>
          </div>
          <ol class="flex flex-col gap-3.5 text-sm">
            <.timeline_item state={:done} title={gettext("Authorization request sent")} />
            <.timeline_item
              state={:running}
              title={gettext("KSeF is issuing a certificate for Firmowid")}
            />
            <.timeline_item
              state={:waiting}
              title={gettext("Cost and sales invoices from the last 30 days")}
            />
          </ol>
          <.primary_action
            id="ksef-next"
            patch={OrganizationNavigation.first_steps_path(:bank)}
            title={gettext("Next: connect the bank")}
            hint={gettext("Connecting continues in the background")}
            class="max-lg:hidden"
          />
        <% true -> %>
          <div class="flex flex-col gap-4">
            <h1 class={heading_styles()}>
              {gettext("Connect KSeF. Invoices will arrive by themselves.")}
            </h1>
            <p class={lead_styles()}>
              {gettext(
                "Cost invoices from the last 30 days will appear in Firmowid, and you will send sales invoices in one click."
              )}
            </p>
          </div>
          <.ksef_auth_segments method={@ksef_auth_method} />
          <%= if @ksef_auth_method == :certificate do %>
            <.ksef_certificate_form
              upload={@uploads.ksef_credentials}
              failure={@ksef_failure}
            />
          <% else %>
            <.ksef_request_form
              upload={@uploads.signed_auth_token_request}
              file={@ksef_uploaded_file}
              challenge={not is_nil(@ksef_auth_challenge)}
              failure={@ksef_failure}
            />
          <% end %>
      <% end %>
    </div>
    """
  end

  defp step_panel(%{step: :bank} = assigns) do
    ~H"""
    <div class="flex w-full flex-col gap-6">
      <%!-- KSeF fetches on its own, so the bank step shows how far it has got. --%>
      <p
        :if={@ksef_auth_status == :working and @ksef_fetching?}
        class="flex w-fit items-center gap-2.5 rounded-full border border-grey-200 bg-white py-1.5 pr-3.5 pl-2.5 text-sm text-grey-600"
      >
        <span class="size-3.5 shrink-0 rounded-full border-2 border-grey-200 border-t-moss-700 motion-safe:animate-spin"></span>
        {ngettext(
          "KSeF: %{count} invoice so far, fetching more",
          "KSeF: %{count} invoices so far, fetching more",
          @invoice_count
        )}
      </p>
      <%!-- A failed return from the bank is reported whatever the step already knows. --%>
      <.error_toast
        :if={@bank_connection_failed?}
        title={gettext("Could not connect to the bank.")}
        text={
          gettext(
            "Logging in to the bank was interrupted or expired. Try again or choose another bank."
          )
        }
        on_close="dismiss_bank_error"
      />
      <%= if @bank_accounts != [] or @bank_pending? do %>
        <div class="flex flex-col gap-4">
          <h1 class={heading_styles()}>
            <%= cond do %>
              <% bank_synced?(@bank_accounts) -> %>
                {gettext("The bank is connected.")}
              <% @bank_accounts != [] -> %>
                {gettext("The account has been added.")}
              <% true -> %>
                {gettext("Waiting for the bank's consent.")}
            <% end %>
          </h1>
          <p class={lead_styles()}>
            <%= cond do %>
              <% bank_synced?(@bank_accounts) -> %>
                {gettext("Transfers will be matched with invoices automatically.")}
              <% @bank_accounts != [] -> %>
                {gettext("You can connect the bank at any time in the settings.")}
              <% true -> %>
                {gettext(
                  "The bank confirms the consent within a minute or two. The stamp will appear by itself."
                )}
            <% end %>
          </p>
        </div>
        <.primary_action
          id="bank-next"
          patch={OrganizationNavigation.first_steps_path(:plan)}
          title={gettext("Next: your plan")}
          hint={gettext("See what the Free plan includes")}
          class="max-lg:hidden"
        />
      <% else %>
        <div class="flex flex-col gap-4">
          <h1 class={heading_styles()}>{gettext("Connect the company bank account.")}</h1>
          <p class={lead_styles()}>
            {gettext(
              "We will check which invoices are already paid and which are waiting for a transfer."
            )}
          </p>
        </div>
        <p
          :if={not @bank_connection_failed?}
          class="flex min-h-16 items-center gap-3 rounded border border-grey-700/10 bg-white px-4 py-3 text-sm/[1.35] text-black"
        >
          <Lucideicons.info class="size-4 shrink-0" aria-hidden="true" />
          {gettext("Read-only access. We see transfers, but we cannot make any payment.")}
        </p>
        <div class="flex flex-col gap-2">
          <.form for={%{}} id="bank-search" phx-change="search_banks">
            <label class="flex h-10 items-center gap-2 rounded border border-grey-200 bg-grey-100 p-2 focus-within:border-grey-900">
              <Lucideicons.search class="size-6 shrink-0 text-grey-700" aria-hidden="true" />
              <span class="sr-only">{gettext("Search for your bank")}</span>
              <input
                name="query"
                value={@bank_query}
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
              <p class="text-sm text-grey-600">
                {gettext(
                  "We cannot load the banks right now. Try again in a moment or skip this step."
                )}
              </p>
            </div>
            <div
              :if={visible_institutions(@institutions, @bank_query) == [] and @institutions != []}
              class="col-span-2 flex flex-col items-center gap-1 rounded border border-dashed border-grey-300 px-6 py-8 text-center"
            >
              <Lucideicons.search class="size-6 text-grey-900" aria-hidden="true" />
              <p class="mt-2 text-sm font-medium text-grey-900">
                {gettext("We did not find “%{query}”.", query: String.trim(@bank_query))}
              </p>
              <p class="text-sm text-grey-600">
                {gettext(
                  "Not every bank offers a connection. Skip this step – you will upload the statement later in Transactions."
                )}
              </p>
            </div>
            <.button
              :for={institution <- visible_institutions(@institutions, @bank_query)}
              id={"institution-#{institution.id}"}
              type="button"
              variant="unstyled"
              phx-click="connect_bank"
              phx-value-id={institution.id}
              phx-value-days={institution.transaction_total_days}
              phx-disable-with
              class="flex min-h-12 min-w-0 items-center gap-3 rounded border border-grey-200 bg-white px-3 py-2 text-left text-sm text-grey-900 transition-colors hover:border-black focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
            >
              <.bank_card name={institution.name} institution_id={institution.id} />
              <%!-- Two lines, so banks sharing a first word stay apart on a phone. --%>
              <span class="line-clamp-2 min-w-0" title={institution.name}>{institution.name}</span>
            </.button>
          </div>
        </div>
        <p class="flex flex-wrap items-center gap-1.5 text-sm">
          <span class="text-grey-600">{gettext("Your bank is not on the list?")}</span>
          <.link
            kind="unstyled"
            patch={OrganizationNavigation.first_steps_path(:plan)}
            class="font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
          >
            {gettext("Skip for now")}
          </.link>
        </p>
      <% end %>
    </div>
    """
  end

  defp step_panel(%{step: :plan} = assigns) do
    ~H"""
    <div class="flex w-full flex-col gap-6">
      <div class="flex flex-col gap-4">
        <h1 class={["text-balance", heading_styles()]}>{gettext("You start for free.")}</h1>
        <p class={lead_styles()}>
          {gettext("The Free plan needs no card and does not run out after a trial.")}
        </p>
      </div>
      <dl class="flex w-full flex-col divide-y divide-grey-200 overflow-hidden rounded border border-grey-200 bg-white text-sm">
        <div
          :for={{label, value} <- free_plan_limits()}
          class="flex items-center justify-between gap-3 p-3 sm:gap-4 sm:px-4"
        >
          <dt class="text-grey-700">{label}</dt>
          <dd class="shrink-0 text-right font-medium text-grey-900">{value}</dd>
        </div>
      </dl>
      <div class="flex flex-col gap-2 text-sm">
        <p class="font-medium text-grey-900">{gettext("When will you need a paid plan?")}</p>
        <p class="text-grey-700">
          {gettext(
            "Only when the company outgrows the Free plan: a third person on the team, a second bank account or a fourth project. We will write to you before you reach the limit."
          )}
        </p>
        <p class="text-grey-700">{Worksheet.free_accountants_text()}</p>
      </div>
      <.primary_action
        id="plan-next"
        patch={OrganizationNavigation.first_steps_path(:gotowe)}
        title={gettext("Continue")}
        class="max-lg:hidden"
      />
    </div>
    """
  end

  defp step_panel(%{step: :gotowe} = assigns) do
    ~H"""
    <div class="flex w-full flex-col gap-6">
      <div class="flex flex-col gap-4">
        <h1 class={heading_styles()}>
          {(all_stamped?(assigns) && gettext("The company is ready.")) ||
            gettext("The company is almost ready.")}
        </h1>
        <p class={lead_styles()}>
          <%= if all_stamped?(assigns) do %>
            {gettext(
              "The card has all the stamps. You can finish a skipped step at any time in the company settings."
            )}
          <% else %>
            <span :if={@ksef_auth_status == :working}>
              {ngettext(
                "%{count} cost invoice arrived from KSeF, and new ones will keep arriving.",
                "%{count} cost invoices arrived from KSeF, and new ones will keep arriving.",
                @invoice_count
              )}
            </span>
            <span :if={bank_synced?(@bank_accounts)}>
              {gettext("Transfers will be matched with invoices.")}
            </span>
            {connect_later_hint(@ksef_auth_status == :working, bank_synced?(@bank_accounts))}
          <% end %>
        </p>
      </div>
      <.form for={%{}} id="finish-form" phx-submit="finish" class="flex flex-col gap-6">
        <fieldset class="flex w-full flex-col">
          <legend class="text-sm font-medium text-grey-900">
            {gettext("How did you hear about Firmowid?")}
          </legend>
          <p class="mt-0.5 text-sm text-grey-600">
            {gettext("Optional... but it helps us a lot.")}
          </p>
          <div class="mt-3 flex flex-wrap gap-2">
            <label
              :for={{label, source} <- heard_from_options()}
              class="cursor-pointer rounded border border-grey-200 bg-white px-3 py-1.5 text-sm/[1.125rem] font-medium text-grey-700 transition-colors hover:border-grey-400 has-checked:border-teal-400 has-checked:bg-teal-200 has-checked:text-teal-700 has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-black"
            >
              <input type="radio" name="heard_from" value={source} class="sr-only" />
              {label}
            </label>
          </div>
        </fieldset>
        <%= if @connecting_client do %>
          <.button
            variant="unstyled"
            id="go-to-app"
            type="submit"
            class="flex w-full items-center gap-3 rounded bg-black px-4 py-3 text-left text-white transition-colors hover:bg-grey-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black max-lg:hidden"
          >
            <.client_logo app={@connecting_client.app} class="size-8 rounded p-1.5" />
            <span class="flex-1">
              <span class="block text-base font-medium">
                {gettext("Connect with %{client}", client: @connecting_client.name)}
              </span>
              <span class="block text-sm text-white/65">
                {gettext("Approve the connection and return to %{client}",
                  client: @connecting_client.name
                )}
              </span>
            </span>
            <Lucideicons.chevron_right class="size-5" aria-hidden="true" />
          </.button>
        <% else %>
          <.button
            variant="unstyled"
            id="go-to-app"
            type="submit"
            class={["max-lg:hidden", main_button_styles()]}
          >
            {gettext("Go to Firmowid")}
            <Lucideicons.chevron_right class="size-5" aria-hidden="true" />
          </.button>
        <% end %>
      </.form>
    </div>
    """
  end

  # ── Bottom sheet (phones and tablets) ────────────────────────────────

  defp sheet_stamps(assigns) do
    [
      %{
        kind: :industry,
        state: :done,
        text: industry_stamp_text(assigns.current_org.industry),
        icon: :receipt,
        rotate: -9,
        label: gettext("Industry"),
        hint: ""
      },
      sheet_ksef_stamp(ksef_stamp(assigns)),
      sheet_bank_stamp(bank_stamp(assigns))
    ]
  end

  defp sheet_ksef_stamp(:done), do: %{kind: :ksef, state: :done, rotate: 3, label: "KSeF", hint: ""}

  defp sheet_ksef_stamp(:connecting),
    do: %{kind: :ksef, state: :waiting, rotate: 3, label: "KSeF", hint: gettext("connecting")}

  defp sheet_ksef_stamp(:active), do: %{kind: :ksef, state: :preview, rotate: 3, label: "KSeF", hint: ""}

  defp sheet_ksef_stamp(:waiting),
    do: %{kind: :ksef, state: :waiting, rotate: 3, label: "KSeF", hint: gettext("step %{number}", number: 4)}

  defp sheet_bank_stamp(:done), do: %{kind: :bank, state: :done, rotate: -5, label: gettext("Bank"), hint: ""}

  defp sheet_bank_stamp(:pending),
    do: %{kind: :bank, state: :waiting, rotate: -5, label: gettext("Bank"), hint: gettext("connecting")}

  defp sheet_bank_stamp(:active), do: %{kind: :bank, state: :preview, rotate: -5, label: gettext("Bank"), hint: ""}

  defp sheet_bank_stamp(:waiting),
    do: %{kind: :bank, state: :waiting, rotate: -5, label: gettext("Bank"), hint: gettext("step %{number}", number: 5)}

  attr :suffix, :string, required: true

  defp sheet_action(%{step: :ksef, ksef_auth_status: status} = assigns)
       when status in [:working, :refreshing | @connecting] do
    ~H"""
    <.primary_action
      id={"mobile-ksef-next" <> @suffix}
      patch={OrganizationNavigation.first_steps_path(:bank)}
      title={gettext("Next: connect the bank")}
      size={:large}
    />
    """
  end

  defp sheet_action(%{step: :ksef} = assigns) do
    assigns =
      assigns
      |> assign(
        :ksef_form,
        if(assigns.ksef_auth_method == :certificate,
          do: "ksef-certificate-form",
          else: "ksef-request-form"
        )
      )
      |> assign(:ksef_form_incomplete?, ksef_form_incomplete?(assigns))

    ~H"""
    <.sheet_submit
      id={"mobile-ksef-connect" <> @suffix}
      form={@ksef_form}
      label={gettext("Connect to KSeF")}
      disabled={@ksef_form_incomplete?}
    />
    """
  end

  defp sheet_action(%{step: :bank, bank_accounts: [_account | _accounts]} = assigns), do: sheet_bank_next(assigns)

  defp sheet_action(%{step: :bank, bank_pending?: true} = assigns), do: sheet_bank_next(assigns)

  defp sheet_action(%{step: :plan} = assigns) do
    ~H"""
    <.primary_action
      id={"mobile-plan-next" <> @suffix}
      patch={OrganizationNavigation.first_steps_path(:gotowe)}
      title={gettext("Continue")}
      size={:large}
    />
    """
  end

  defp sheet_action(%{step: :gotowe} = assigns) do
    ~H"""
    <.sheet_submit
      id={"mobile-go-to-app" <> @suffix}
      form="finish-form"
      label={
        if @connecting_client do
          gettext("Connect with %{client}", client: @connecting_client.name)
        else
          gettext("Go to Firmowid")
        end
      }
    />
    """
  end

  # A step without one main action keeps the sheet without a button.
  defp sheet_action(_assigns) do
    assigns = %{}
    ~H|<span class="hidden"></span>|
  end

  defp sheet_bank_next(assigns) do
    ~H"""
    <.primary_action
      id={"mobile-bank-next" <> @suffix}
      patch={OrganizationNavigation.first_steps_path(:plan)}
      title={gettext("Next: your plan")}
      size={:large}
    />
    """
  end

  attr :id, :string, required: true
  attr :form, :string, required: true
  attr :label, :string, required: true
  attr :disabled, :boolean, default: false

  defp sheet_submit(assigns) do
    ~H"""
    <.button
      variant="unstyled"
      id={@id}
      type="submit"
      form={@form}
      disabled={@disabled}
      class={main_button_styles(:large)}
    >
      {@label}
      <Lucideicons.chevron_right class="size-5" aria-hidden="true" />
    </.button>
    """
  end

  # The phone button waits for the same files as the one in the page.
  defp ksef_form_incomplete?(%{ksef_auth_method: :certificate, uploads: uploads}) do
    upload = uploads.ksef_credentials

    credential_entries(upload.entries, ".crt") == [] or
      credential_entries(upload.entries, ".key") == [] or failed_entries?(upload)
  end

  defp ksef_form_incomplete?(%{ksef_auth_challenge: challenge, uploads: uploads}) do
    upload = uploads.signed_auth_token_request

    is_nil(challenge) or upload.entries == [] or failed_entries?(upload)
  end

  # A file the upload refused stays listed, so the step waits until it is removed.
  defp failed_entries?(upload) do
    Enum.any?(upload.entries, &(upload_errors(upload, &1) != []))
  end

  # ── KSeF ─────────────────────────────────────────────────────────────

  attr :method, :atom, required: true

  defp ksef_auth_segments(assigns) do
    ~H"""
    <div
      role="tablist"
      aria-label={gettext("KSeF authentication method")}
      class="flex h-9 w-full items-center gap-0.5 overflow-hidden rounded border border-grey-200 bg-white"
    >
      <%!-- Only the tab whose panel is on the page points at one. --%>
      <.button
        :for={{label, method, panel_id} <- ksef_auth_methods()}
        id={"ksef-auth-tab-#{method}"}
        role="tab"
        variant="unstyled"
        type="button"
        tabindex={if @method == method, do: "0", else: "-1"}
        aria-selected={to_string(@method == method)}
        aria-controls={@method == method && panel_id}
        phx-click="select_ksef_auth_method"
        phx-keydown="ksef_auth_method_key"
        phx-value-method={method}
        class={[
          "flex h-full flex-1 items-center justify-center px-3 text-sm font-medium transition-colors focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-black",
          if(@method == method,
            do: "rounded-l-xs bg-grey-200 text-grey-900",
            else: "rounded-full text-grey-700 hover:bg-grey-50"
          )
        ]}
      >
        {label}
      </.button>
    </div>
    """
  end

  attr :upload, :any, required: true
  attr :file, :map, default: nil
  attr :challenge, :boolean, required: true
  attr :failure, :map, default: nil

  defp ksef_request_form(assigns) do
    ~H"""
    <.form
      for={%{}}
      id="ksef-request-form"
      role="tabpanel"
      aria-labelledby="ksef-auth-tab-trusted_profile"
      phx-change="validate_signed_auth_token_request"
      phx-submit="upload_signed_auth_token_request"
      class="flex w-full flex-col gap-6"
    >
      <div class="flex flex-col gap-5 rounded border border-grey-200 bg-white p-6">
        <div class="flex items-center gap-3">
          <span class={ksef_step_number_styles()} aria-hidden="true">1</span>
          <.button
            variant="unstyled"
            id="download-ksef-auth-token-request"
            type="button"
            phx-hook="KsefAuthDownload"
            phx-click="download_ksef_auth_token_request"
            class="cursor-pointer text-left text-sm font-medium text-grey-700 underline-offset-4 transition-colors hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black active:opacity-80"
          >
            {gettext("Download the access request")}
          </.button>
        </div>
        <div class="flex items-start gap-3">
          <span class={ksef_step_number_styles()} aria-hidden="true">2</span>
          <div class="flex min-w-0 flex-col gap-0.5">
            <p class="text-sm font-medium text-grey-900">{gettext("Sign the file")}</p>
            <p class="text-sm text-grey-600">
              <.ksef_sentence
                text={
                  gettext("Sign the downloaded file with %{link} or a qualified signature.",
                    link: "__LINK__"
                  )
                }
                href="https://podpis.gov.pl/podpisz-dokument-elektronicznie/"
                link_label={pgettext("KSeF signing link", "Trusted Profile")}
              />
              {gettext("You have 10 minutes from the download to sign and upload it.")}
            </p>
          </div>
        </div>
        <div class="flex items-start gap-3">
          <span class={ksef_step_number_styles()} aria-hidden="true">3</span>
          <div class="flex min-w-0 flex-1 flex-col gap-2">
            <p class="text-sm font-medium text-grey-900">{gettext("Upload the signed file")}</p>
            <%!-- The input never leaves the page, so its focus ring marks the whole upload area. --%>
            <div class="flex flex-col gap-1 rounded has-[input:focus-visible]:outline-2 has-[input:focus-visible]:outline-offset-2 has-[input:focus-visible]:outline-black">
              <%= cond do %>
                <% @upload.entries != [] -> %>
                  <div :for={entry <- @upload.entries} class="flex flex-col gap-1">
                    <div class={ksef_file_row_styles()}>
                      <Lucideicons.file_text class="size-5 shrink-0 text-grey-700" aria-hidden="true" />
                      <div class="flex min-w-0 flex-1 flex-col gap-0.5">
                        <p
                          class="truncate text-sm font-medium text-grey-900"
                          title={entry.client_name}
                        >
                          {entry.client_name}
                        </p>
                        <p class="text-xs text-grey-600">{file_size(entry.client_size)}</p>
                      </div>
                      <.button
                        variant="unstyled"
                        type="button"
                        phx-click="cancel_ksef_upload"
                        phx-value-ref={entry.ref}
                        aria-label={gettext("Remove the file")}
                        class="grid size-4 shrink-0 place-items-center rounded text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
                      >
                        <Lucideicons.x class="size-4" aria-hidden="true" />
                      </.button>
                    </div>
                    <p
                      :for={error <- upload_errors(@upload, entry)}
                      class="text-sm text-brick-700"
                      role="alert"
                    >
                      {request_upload_error(error)}
                    </p>
                  </div>
                <% @file -> %>
                  <div class={ksef_file_row_styles()}>
                    <Lucideicons.file_text class="size-5 shrink-0 text-grey-700" aria-hidden="true" />
                    <div class="flex min-w-0 flex-1 flex-col gap-0.5">
                      <p class="truncate text-sm font-medium text-grey-900" title={@file.name}>
                        {@file.name}
                      </p>
                      <p class="text-xs text-grey-600">{file_size(@file.size)}</p>
                    </div>
                  </div>
                <% true -> %>
                  <label
                    for={@upload.ref}
                    phx-drop-target={@upload.ref}
                    class="flex cursor-pointer flex-col items-center justify-center gap-1 rounded border border-dashed border-grey-300 bg-grey-50 px-4 py-5 text-center transition-colors hover:border-grey-500 active:opacity-80"
                  >
                    <Lucideicons.upload class="size-5 text-grey-900" aria-hidden="true" />
                    <span class="text-sm font-medium text-grey-900">
                      {gettext("Drag the .xml file")}
                    </span>
                    <span class="flex items-center gap-1">
                      <span class="text-sm text-grey-600">
                        {pgettext("upload-dropzone", "or")}
                      </span>
                      <span class="text-sm font-medium text-grey-700 underline-offset-4 hover:underline">
                        {gettext("choose from disk")}
                      </span>
                    </span>
                  </label>
              <% end %>
              <.live_file_input upload={@upload} class="sr-only" />
            </div>
            <p :for={error <- upload_errors(@upload)} class="text-sm text-brick-700" role="alert">
              {request_upload_error(error)}
            </p>
          </div>
        </div>
      </div>
      <.ksef_submit
        failure={@failure}
        disabled={not @challenge or @upload.entries == [] or failed_entries?(@upload)}
      />
    </.form>
    """
  end

  attr :failure, :map, default: nil
  attr :disabled, :boolean, required: true

  defp ksef_submit(assigns) do
    ~H"""
    <div class="flex w-full flex-col gap-3">
      <.error_toast
        :if={@failure}
        title={gettext("KSeF rejected the file.")}
        text={failure_message(@failure)}
        on_close="dismiss_ksef_error"
      />
      <.button
        variant="unstyled"
        type="submit"
        disabled={@disabled}
        phx-disable-with={gettext("Connecting to KSeF…")}
        class={["max-lg:hidden", main_button_styles()]}
      >
        {gettext("Connect to KSeF")}
      </.button>
      <p class="flex flex-wrap items-center gap-1.5 text-sm">
        <span class="text-grey-600">{gettext("Don't have access right now?")}</span>
        <.link
          kind="unstyled"
          patch={OrganizationNavigation.first_steps_path(:bank)}
          class="font-medium text-grey-700 underline-offset-4 hover:text-grey-900 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
        >
          {gettext("I will do it later")}
        </.link>
      </p>
    </div>
    """
  end

  attr :upload, :any, required: true
  attr :failure, :map, default: nil

  defp ksef_certificate_form(assigns) do
    cert_entries = credential_entries(assigns.upload.entries, ".crt")
    key_entries = credential_entries(assigns.upload.entries, ".key")

    assigns =
      assign(assigns,
        cert_entries: cert_entries,
        key_entries: key_entries,
        rejected_entries: assigns.upload.entries -- (cert_entries ++ key_entries)
      )

    ~H"""
    <.form
      for={%{}}
      id="ksef-certificate-form"
      role="tabpanel"
      aria-labelledby="ksef-auth-tab-certificate"
      phx-change="validate_ksef_certificate"
      phx-submit="save_ksef_certificate"
      class="flex w-full flex-col gap-6"
    >
      <div class="flex flex-col gap-5 rounded border border-grey-200 bg-white p-6">
        <div class="flex items-start gap-3">
          <span class={ksef_step_number_styles()} aria-hidden="true">1</span>
          <div class="flex min-w-0 flex-col gap-0.5">
            <p class="text-sm font-medium text-grey-900">
              {gettext("Generate a KSeF certificate")}
            </p>
            <p class="text-sm text-grey-600">
              <.ksef_sentence
                text={
                  gettext(
                    "Go to %{link}, sign in and generate a certificate with the purpose %{purpose}.",
                    link: "__LINK__",
                    purpose: "__PURPOSE__"
                  )
                }
                href="https://ap.ksef.mf.gov.pl/web/"
                link_label="KSeF"
                purpose="„Uwierzytelnienie w systemie KSeF”"
              />
            </p>
          </div>
        </div>
        <div class="flex items-start gap-3">
          <span class={ksef_step_number_styles()} aria-hidden="true">2</span>
          <div class="flex min-w-0 flex-1 flex-col gap-3">
            <p class="text-sm font-medium text-grey-900">
              {gettext("Upload the certificate and private key")}
            </p>
            <%!-- A single upload holds both files, so one input serves both drop zones.
            It never leaves the page, and its focus ring marks the whole upload area. --%>
            <div class="flex flex-col gap-3 rounded has-[input:focus-visible]:outline-2 has-[input:focus-visible]:outline-offset-2 has-[input:focus-visible]:outline-black">
              <div class="flex flex-col gap-1.5">
                <p class="text-sm text-grey-700">{gettext("Certificate (.crt)")}</p>
                <%= if @cert_entries == [] do %>
                  <.ksef_credential_dropzone upload={@upload} />
                <% else %>
                  <.ksef_credential_file :for={entry <- @cert_entries} entry={entry} upload={@upload} />
                <% end %>
              </div>
              <div class="flex flex-col gap-1.5">
                <p class="text-sm text-grey-700">{gettext("Private key (.key)")}</p>
                <%= if @key_entries == [] do %>
                  <.ksef_credential_dropzone upload={@upload} />
                <% else %>
                  <.ksef_credential_file :for={entry <- @key_entries} entry={entry} upload={@upload} />
                <% end %>
              </div>
              <%!-- A file the upload refused keeps its row, so it can be removed. --%>
              <.ksef_credential_file
                :for={entry <- @rejected_entries}
                entry={entry}
                upload={@upload}
              />
              <.live_file_input upload={@upload} class="sr-only" />
            </div>
            <p :for={error <- upload_errors(@upload)} class="text-sm text-brick-700" role="alert">
              {present_upload_error(error)}
            </p>
            <.auth_field
              id="ksef-key-password"
              name="private_key_password"
              type="password"
              label={gettext("Key password")}
              placeholder={gettext("Password set when generating the key")}
              required
            />
          </div>
        </div>
      </div>
      <.ksef_submit
        failure={@failure}
        disabled={@cert_entries == [] or @key_entries == [] or failed_entries?(@upload)}
      />
    </.form>
    """
  end

  attr :upload, :any, required: true

  defp ksef_credential_dropzone(assigns) do
    ~H"""
    <label
      for={@upload.ref}
      phx-drop-target={@upload.ref}
      class="flex cursor-pointer flex-wrap items-center justify-center gap-x-2 gap-y-1 rounded border border-dashed border-grey-300 bg-grey-50 p-3 text-center transition-colors hover:border-grey-500 active:opacity-80"
    >
      <Lucideicons.upload class="size-4 shrink-0 text-grey-600" aria-hidden="true" />
      <span class="text-sm text-grey-600">
        {pgettext("upload-dropzone", "Drag a file or")}
      </span>
      <span class="text-sm font-medium text-grey-700 underline-offset-4 hover:underline">
        {gettext("choose from disk")}
      </span>
    </label>
    """
  end

  attr :upload, :any, required: true
  attr :entry, :map, required: true

  defp ksef_credential_file(assigns) do
    ~H"""
    <div class="flex flex-col gap-1">
      <div class={ksef_file_row_styles()}>
        <Lucideicons.file_text class="size-5 shrink-0 text-grey-700" aria-hidden="true" />
        <div class="flex min-w-0 flex-1 flex-col gap-0.5">
          <p class="truncate text-sm font-medium text-grey-900" title={@entry.client_name}>
            {@entry.client_name}
          </p>
          <p class="text-xs text-grey-600">{file_size(@entry.client_size)}</p>
        </div>
        <.button
          variant="unstyled"
          type="button"
          phx-click="cancel_ksef_credential"
          phx-value-ref={@entry.ref}
          aria-label={gettext("Remove the file")}
          class="grid size-4 shrink-0 place-items-center rounded text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
        >
          <Lucideicons.x class="size-4" aria-hidden="true" />
        </.button>
      </div>
      <p :for={error <- upload_errors(@upload, @entry)} class="text-sm text-brick-700" role="alert">
        {present_upload_error(error)}
      </p>
    </div>
    """
  end

  # The connection a company already has: its status, how it authenticates,
  # when it expires and the one thing the first steps do with it — disconnecting.
  # Figma does not draw this state, so the panel reuses the plan rows: one white
  # box with a line between the rows.
  attr :ksef_credential, :any, required: true
  attr :ksef_auth_status, :atom, required: true

  defp ksef_connection_details(assigns) do
    ~H"""
    <div class="flex w-full flex-col divide-y divide-grey-200 overflow-hidden rounded border border-grey-200 bg-white text-sm">
      <div class="flex items-center justify-between gap-4 px-4 py-3">
        <span class="text-grey-700">{gettext("Status")}</span>
        <%= cond do %>
          <% @ksef_auth_status == :refreshing -> %>
            <span class="inline-flex items-center gap-1.5 font-medium text-grey-700">
              {gettext("KSeF certificate is being renewed")}
              <span class="size-4 shrink-0 rounded-full border-2 border-grey-200 border-t-moss-700 motion-safe:animate-spin"></span>
            </span>
          <% Connection.expired?(@ksef_credential) -> %>
            <span class="inline-flex items-center gap-1.5 font-medium text-brick-700">
              {gettext("The access has expired")}
              <Lucideicons.circle_x class="size-4" aria-hidden="true" />
            </span>
          <% true -> %>
            <span class="inline-flex items-center gap-1.5 font-medium text-moss-700">
              {gettext("Connected to KSeF")}
              <Lucideicons.circle_check class="size-4" aria-hidden="true" />
            </span>
        <% end %>
      </div>
      <div class="flex items-center justify-between gap-4 px-4 py-3">
        <span class="text-grey-700">{gettext("Authorization type")}</span>
        <span class="text-right font-medium text-grey-900">
          {auth_type_label(@ksef_credential.auth_type)}
        </span>
      </div>
      <div class="flex items-center justify-between gap-4 px-4 py-3">
        <span class="text-grey-700">{gettext("Expiry date")}</span>
        <span class="text-right font-medium text-grey-900">
          {(@ksef_credential.expires_on &&
              Calendar.strftime(@ksef_credential.expires_on, "%d.%m.%Y")) || "-"}
        </span>
      </div>
      <div class="flex flex-wrap items-center gap-x-4 gap-y-2 px-4 py-3">
        <.button
          variant="unstyled"
          type="button"
          class="cursor-pointer text-sm text-grey-600 underline-offset-2 transition-colors hover:text-brick-700 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brick-700"
          {%{popovertarget: "confirm_disconnect_ksef"}}
        >
          {gettext("Disconnect")}
        </.button>
      </div>
    </div>
    <div
      id="confirm_disconnect_ksef"
      popover
      role="alertdialog"
      aria-labelledby="confirm_disconnect_ksef_title"
      class="m-auto w-[min(90vi,32rem)] rounded-lg border border-grey-200 bg-white p-6 shadow-floating"
    >
      <h3 id="confirm_disconnect_ksef_title" class="text-lg font-semibold text-grey-900">
        {gettext("Confirm disconnection")}
      </h3>
      <p class="mbs-3 text-sm text-grey-700">
        {gettext("Disconnecting will stop the current KSeF integration for this organization.")}
      </p>
      <div class="mbs-6 flex flex-wrap justify-end gap-3">
        <.button
          type="button"
          variant="tertiary"
          size="small"
          {%{popovertarget: "confirm_disconnect_ksef", popovertargetaction: "hide"}}
        >
          {gettext("Cancel")}
        </.button>
        <.button
          type="button"
          variant="destructive"
          size="small"
          phx-click="disconnect_ksef"
          {%{popovertarget: "confirm_disconnect_ksef", popovertargetaction: "hide"}}
        >
          {gettext("Disconnect")}
        </.button>
      </div>
    </div>
    """
  end

  defp auth_type_label(:token), do: gettext("Token")
  defp auth_type_label(:certificate), do: gettext("Certificate")
  defp auth_type_label(:generated_certificate), do: gettext("Certificate generated by Firmowid")

  # A translated sentence with a link inside it: the text carries a `__LINK__`
  # marker (and `__PURPOSE__` where KSeF names its own value), so the sentence
  # stays whole and translatable while the link keeps its target.
  attr :text, :string, required: true
  attr :href, :string, required: true
  attr :link_label, :string, required: true
  attr :purpose, :string, default: nil

  defp ksef_sentence(assigns) do
    assigns =
      assign(
        assigns,
        :parts,
        Regex.split(~r/__LINK__|__PURPOSE__/, assigns.text, include_captures: true)
      )

    ~H"""
    <span phx-no-format><%= for part <- @parts do %><%= case part do %><% "__LINK__" -> %><.link
          kind="unstyled"
          external={@href}
          target="_blank"
          rel="noopener noreferrer"
          class="font-medium text-grey-900 underline underline-offset-2">{@link_label}</.link><% "__PURPOSE__" -> %><span
          class="font-medium text-grey-900">{@purpose}</span><% text -> %>{text}<% end %><% end %></span>
    """
  end

  defp ksef_auth_methods do
    [
      {gettext("Trusted Profile"), :trusted_profile, "ksef-request-form"},
      {gettext("KSeF certificate"), :certificate, "ksef-certificate-form"}
    ]
  end

  defp other_ksef_auth_method(method) do
    Enum.find_value(ksef_auth_methods(), fn {_label, candidate, _panel} ->
      candidate != method && candidate
    end)
  end

  defp ksef_step_number_styles,
    do: "grid size-6 shrink-0 place-items-center rounded-full bg-grey-100 text-xs font-medium text-grey-700"

  defp ksef_file_row_styles, do: "flex items-center gap-3 rounded border border-grey-200 bg-white p-3"

  defp main_button_styles(size \\ :regular) do
    "flex w-full items-center justify-center rounded bg-black font-medium text-white transition-[color,background-color,scale] duration-150 ease-out hover:bg-grey-800 active:scale-97 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black disabled:cursor-not-allowed disabled:bg-grey-800 disabled:text-grey-400 " <>
      case size do
        :large -> "h-12 gap-2 px-3 py-1.5 text-base"
        :regular -> "h-9 gap-1.5 px-2.5 py-1.5 text-base"
      end
  end

  defp credential_entries(entries, extension) do
    Enum.filter(entries, &String.ends_with?(String.downcase(&1.client_name || ""), extension))
  end

  attr :title, :string, required: true
  attr :text, :string, required: true
  attr :on_close, :string, required: true

  defp error_toast(assigns) do
    ~H"""
    <div
      role="alert"
      class="flex min-h-19 items-start gap-3 rounded border border-grey-700/10 bg-brick-200 p-4"
    >
      <Lucideicons.circle_alert class="mt-0.5 size-4 shrink-0 text-brick-700" aria-hidden="true" />
      <div class="flex min-w-0 flex-1 flex-col gap-1 text-sm text-brick-700">
        <p class="font-medium">{@title}</p>
        <p class="">{@text}</p>
      </div>
      <.button
        variant="unstyled"
        type="button"
        phx-click={@on_close}
        aria-label={gettext("Close")}
        class="grid size-5 shrink-0 place-items-center rounded text-brick-700 transition-colors hover:text-brick-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brick-700"
      >
        <Lucideicons.x class="size-4" aria-hidden="true" />
      </.button>
    </div>
    """
  end

  # ── Content and copy ─────────────────────────────────────────────────

  # The Free plan as the pricing page offers it.
  defp free_plan_limits do
    %{
      limits: limits,
      monthly_ocr_documents: ocr_documents,
      monthly_assistant_questions: questions
    } =
      PlanCatalog.plan!(:free)

    [
      {gettext("Invoices and KSeF"), gettext("unlimited")},
      {gettext("Users"), Integer.to_string(limits.users)},
      {gettext("Bank accounts with transfer matching"), Integer.to_string(limits.bank_institutions)},
      {gettext("Time tracking"), gettext("up to 3 projects")},
      {gettext("Document OCR"), ngettext("%{count} document a month", "%{count} documents a month", ocr_documents)},
      {gettext("Assistant in the app"), ngettext("%{count} question a month", "%{count} questions a month", questions)}
    ]
  end

  defp heard_from_options do
    [
      {gettext("Search engine"), :search},
      {gettext("ChatGPT or another AI"), :ai_assistant},
      {gettext("A friend"), :recommendation},
      {gettext("My accountant"), :accountant},
      {gettext("Social media"), :social_media},
      {gettext("Somewhere else"), :other}
    ]
  end

  # ── Building blocks ──────────────────────────────────────────────────

  # The form column keeps the gap the step files use: 16px around the form, 24px around the plan.
  defp form_column_styles(step) when step in [:plan, :gotowe],
    do:
      "mx-auto flex w-full max-w-[640px] flex-col gap-6 pt-2 lg:mx-0 lg:w-[404px] lg:shrink-0 lg:pb-[calc(var(--cookie-banner-h,0px)-3rem)] xl:max-w-[404px]"

  defp form_column_styles(_step),
    do:
      "mx-auto flex w-full max-w-[640px] flex-col gap-4 pt-2 max-lg:pt-0 lg:mx-0 lg:w-[404px] lg:max-w-none lg:shrink-0 lg:pb-[calc(var(--cookie-banner-h,0px)-3rem)]"

  defp heading_styles, do: "page-title"

  defp lead_styles, do: "text-base text-grey-700"

  attr :step, :atom, required: true

  defp back_link(assigns) do
    {mode, path} = back_path(assigns.step)
    assigns = assign(assigns, back_mode: mode, back_path_to: path)

    ~H"""
    <.link
      id="onboarding-back"
      kind="unstyled"
      patch={(@back_mode == :patch && @back_path_to) || nil}
      navigate={(@back_mode == :navigate && @back_path_to) || nil}
      class="group flex w-fit items-center gap-1 rounded text-sm font-medium text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black max-lg:hidden"
    >
      <Lucideicons.chevron_left class="size-4" aria-hidden="true" />
      <span>{gettext("Back")}</span>
    </.link>
    """
  end

  # The company details are edited on the onboarding page, which saves them instead of creating a company.
  defp back_path(:ksef), do: {:navigate, OrganizationNavigation.onboarding_path(:branza)}
  defp back_path(:bank), do: {:patch, OrganizationNavigation.first_steps_path(:ksef)}
  defp back_path(:plan), do: {:patch, OrganizationNavigation.first_steps_path(:bank)}

  # The header's chevron goes back the same way the link under it does.
  defp header_back(:gotowe), do: nil

  defp header_back(step) do
    case back_path(step) do
      {:navigate, path} -> {:navigate, path}
      {:patch, path} -> path
    end
  end

  defp step_number(:ksef), do: 4
  defp step_number(:bank), do: 5
  defp step_number(_plan_or_gotowe), do: :done

  attr :fetching?, :boolean, required: true
  attr :invoices, :integer, required: true

  defp fetch_progress(assigns) do
    ~H"""
    <ol class="flex flex-col gap-3.5 text-sm">
      <.timeline_item state={:done} title={gettext("KSeF issued a certificate for Firmowid")} />
      <.timeline_item
        state={(@fetching? && :running) || :done}
        title={gettext("Cost and sales invoices from the last 30 days")}
        hint={
          ngettext(
            "%{count} invoice so far, the number grows live",
            "%{count} invoices so far, the number grows live",
            @invoices
          )
        }
      />
    </ol>
    <p :if={@fetching?} class="text-[0.8125rem]/relaxed text-grey-600">
      {gettext(
        "This usually takes a dozen or so seconds. With many invoices KSeF may need even several dozen minutes."
      )}
    </p>
    """
  end

  attr :state, :atom, required: true, values: [:done, :running, :waiting]
  attr :title, :string, required: true
  attr :hint, :string, default: nil

  defp timeline_item(assigns) do
    ~H"""
    <li class={["flex items-start gap-3", @state == :waiting && "text-grey-600"]}>
      <span
        :if={@state == :done}
        class="grid size-5.5 shrink-0 place-items-center rounded-full bg-moss-200 text-moss-700"
      >
        <Lucideicons.check class="size-3.5" aria-hidden="true" />
      </span>
      <span
        :if={@state == :running}
        class="size-5.5 shrink-0 rounded-full border-2 border-moss-200 border-t-moss-700 motion-safe:animate-spin"
      ></span>
      <span
        :if={@state == :waiting}
        class="size-5.5 shrink-0 rounded-full border-[1.5px] border-dashed border-grey-400"
      ></span>
      <span>
        {@title}
        <span :if={@hint} class="mt-0.5 block text-[0.8125rem] text-grey-600">{@hint}</span>
      </span>
    </li>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :hint, :string, default: nil
  attr :patch, :string, required: true

  attr :size, :atom,
    default: :regular,
    values: [:regular, :large],
    doc: "the step button in the page, or the taller one of the bottom sheet"

  attr :class, :any,
    default: nil,
    doc: "the wrapper, hidden on phones where the sheet holds the button"

  defp primary_action(assigns) do
    ~H"""
    <div class={["flex flex-col gap-2", @class]}>
      <.link id={@id} kind="unstyled" patch={@patch} class={main_button_styles(@size)}>
        {@title}
        <Lucideicons.chevron_right class="size-5" aria-hidden="true" />
      </.link>
      <p :if={@hint && @size == :regular} class="text-sm text-grey-600">{@hint}</p>
    </div>
    """
  end

  defp file_size(nil), do: ""

  defp file_size(bytes) when is_integer(bytes) do
    "#{max(1, div(bytes + 1023, 1024))} KB"
  end

  defp present_upload_error(:too_large), do: gettext("The file is too large.")
  defp present_upload_error(:too_many_files), do: gettext("Choose exactly two files.")
  defp present_upload_error(:not_accepted), do: gettext("Only .crt and .key files are allowed.")
  defp present_upload_error(_error), do: gettext("The file could not be uploaded.")

  # The signed request takes one .xml file, so it names its own file type and limit.
  defp request_upload_error(:too_many_files), do: gettext("You can upload only one file.")
  defp request_upload_error(:not_accepted), do: gettext("Only .xml files are allowed.")
  defp request_upload_error(error), do: present_upload_error(error)

  defp failure_message(%{reason: :certificate_limit_exhausted}),
    do: gettext("The KSeF certificate limit has been reached.")

  defp failure_message(%{reason: :invalid_credentials}) do
    gettext("Could not authenticate with KSeF. Check the certificate, key and password and try again.")
  end

  defp failure_message(%{reason: :authentication_failed}), do: gettext("KSeF authentication failed.")

  defp failure_message(%{reason: :request_expired}) do
    gettext(
      "KSeF accepts an access request for 10 minutes after the download. Download a new one, sign it and upload it."
    )
  end

  defp failure_message(_failure), do: gettext("An error occurred while generating the KSeF certificate.")

  # ── Lifecycle ────────────────────────────────────────────────────────

  @impl true
  def mount(_params, session, socket) do
    scope = socket.assigns.ash_scope

    if connected?(socket) do
      Endpoint.subscribe("cost_invoice:created:#{scope.tenant}")
      Endpoint.subscribe("requisition:linked:#{scope.tenant}")
    end

    {:ok,
     socket
     |> Connection.init(scope)
     |> assign(
       connecting_client: PendingAuthorization.client(session),
       authorization_path: PendingAuthorization.return_path(session),
       page_title: gettext("First steps"),
       # The first steps are a page of their own, without the app navigation.
       focused: true,
       no_padding: true,
       # Until the first steps are done every page leads back here, so the way out is logging out.
       exit_path:
         if(
           not UserAuth.first_steps_pending?(
             socket.assigns.current_user,
             socket.assigns.current_org
           ),
           do: UserAuth.signed_in_path_for_user(socket.assigns.current_user, scope.tenant)
         ),
       connecting: @connecting,
       institutions: [],
       institutions_failed?: false,
       bank_query: "",
       bank_connection_failed?: false,
       ksef_uploaded_file: nil,
       fetch_check_scheduled?: false
     )
     |> assign_invoice_count()
     |> assign_bank()
     |> assign_stamped_on_arrival()
     |> schedule_fetch_check()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    previous_step = socket.assigns[:step]

    socket =
      socket
      |> assign(:step, step(params, socket.assigns))
      |> assign(:bank_connection_failed?, false)
      |> handle_bank_return(params)

    socket = if socket.assigns.step == :bank, do: assign_institutions(socket), else: socket

    {:noreply, capture_step_viewed(socket, previous_step)}
  end

  @impl true
  def handle_event("search_banks", %{"query" => query}, socket) do
    {:noreply, assign(socket, :bank_query, query)}
  end

  def handle_event("connect_bank", %{"id" => institution_id, "days" => days}, socket) do
    # GoCardless appends its own query to the redirect, so it gets none of ours;
    # the bare ref brings the owner back to the bank step.
    redirect_url = Endpoint.url() <> OrganizationNavigation.first_steps_path()

    case Finances.create_requisition(institution_id, String.to_integer(days), redirect_url,
           scope: socket.assigns.ash_scope
         ) do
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

  def handle_event("finish", params, socket) do
    %{current_user: user, current_org: organization, ash_scope: scope} = socket.assigns

    socket =
      if UserAuth.first_steps_pending?(user, organization) do
        Core.complete_organization_onboarding!(organization, scope: scope)
        PosthogBusinessEvents.capture(socket, :onboarding_completed, heard_from(params))
      else
        socket
      end

    case socket.assigns.authorization_path do
      # An AI client waits for the company: its consent screen is a page outside LiveView.
      path when is_binary(path) -> {:noreply, redirect(socket, to: path)}
      # The inbox gathers what the new company needs to do next.
      nil -> {:noreply, push_navigate(socket, to: InboxNavigation.inbox_path(:company))}
    end
  end

  # The upload is consumed on submit, so the connecting view remembers which file went in.
  # A refused file is not remembered, so the owner can choose another one straight away.
  def handle_event("upload_signed_auth_token_request", params, socket) do
    file = List.first(socket.assigns.uploads.signed_auth_token_request.entries)

    {:noreply, socket} =
      Connection.handle_event(
        "upload_signed_auth_token_request",
        params,
        socket,
        socket.assigns.ash_scope
      )

    remembered =
      if socket.assigns.ksef_auth_status in @connecting, do: file && remembered_file(file)

    {:noreply, assign(socket, :ksef_uploaded_file, remembered)}
  end

  def handle_event("select_ksef_auth_method", params, socket) do
    {:noreply, socket} =
      Connection.handle_event("select_ksef_auth_method", params, socket, socket.assigns.ash_scope)

    {:noreply, assign(socket, :ksef_uploaded_file, nil)}
  end

  # A tablist walks its tabs with the arrow keys; with two methods either arrow
  # moves to the other tab.
  def handle_event("ksef_auth_method_key", %{"key" => key}, socket) when key in ["ArrowRight", "ArrowLeft"] do
    method = other_ksef_auth_method(socket.assigns.ksef_auth_method)
    handle_event("select_ksef_auth_method", %{"method" => Atom.to_string(method)}, socket)
  end

  def handle_event("ksef_auth_method_key", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_ksef_upload", %{"ref" => ref}, socket) do
    {:noreply,
     socket
     |> cancel_upload(:signed_auth_token_request, ref)
     |> assign(:ksef_uploaded_file, nil)}
  end

  def handle_event("cancel_ksef_credential", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :ksef_credentials, ref)}
  end

  def handle_event("dismiss_ksef_error", _params, socket) do
    {:noreply, assign(socket, :ksef_failure, nil)}
  end

  def handle_event("dismiss_bank_error", _params, socket) do
    {:noreply, assign(socket, :bank_connection_failed?, false)}
  end

  def handle_event(event, params, socket)
      when event in [
             "validate_ksef_certificate",
             "download_ksef_auth_token_request",
             "validate_signed_auth_token_request",
             "save_ksef_certificate",
             "disconnect_ksef"
           ] do
    Connection.handle_event(event, params, socket, socket.assigns.ash_scope)
  end

  @impl true
  def handle_info(%Broadcast{topic: "credential:" <> _, payload: %Notification{resource: Credential}} = message, socket) do
    {:noreply, socket} = Connection.handle_info(message, socket, socket.assigns.ash_scope)

    {:noreply,
     socket
     |> forget_refused_upload()
     |> assign(:ksef_fetching?, Ksef.fetching_invoices?(socket.assigns.ash_scope))
     |> schedule_fetch_check()}
  end

  def handle_info(%Broadcast{topic: "offline_certificate:" <> _} = message, socket) do
    Connection.handle_info(message, socket, socket.assigns.ash_scope)
  end

  def handle_info(%Broadcast{topic: "cost_invoice:created:" <> _}, socket) do
    {:noreply, assign_invoice_count(socket)}
  end

  # The status check accepts a requisition in a background job, so the owner's return
  # alone claims nothing: the acceptance event is what marks the connection completed.
  def handle_info(%Broadcast{topic: "requisition:linked:" <> _}, socket) do
    {:noreply,
     socket
     |> PosthogBusinessEvents.capture(:bank_connection_completed)
     |> assign_bank()}
  end

  def handle_info(:check_fetch, socket) do
    socket =
      socket
      |> assign(
        fetch_check_scheduled?: false,
        ksef_fetching?: Ksef.fetching_invoices?(socket.assigns.ash_scope)
      )
      |> assign_invoice_count()

    {:noreply, schedule_fetch_check(socket)}
  end

  # ── State ────────────────────────────────────────────────────────────

  # The last step a company reached is where its setup stopped: a skipped step leaves no other
  # trace. A patch within the page reports the change of step only, while a reload or a reconnect
  # may report the same one again, and the static render reports nothing.
  defp capture_step_viewed(socket, previous_step) do
    if connected?(socket) and socket.assigns.step != previous_step and
         UserAuth.first_steps_pending?(socket.assigns.current_user, socket.assigns.current_org) do
      PosthogBusinessEvents.capture(socket, :onboarding_step_viewed, %{step: socket.assigns.step})
    else
      socket
    end
  end

  # Without a step in the URL, the owner continues where the setup stopped.
  defp step(%{"krok" => "ksef"}, _assigns), do: :ksef
  defp step(%{"krok" => "bank"}, _assigns), do: :bank
  defp step(%{"krok" => "plan"}, _assigns), do: :plan
  defp step(%{"krok" => "gotowe"}, _assigns), do: :gotowe
  defp step(%{"ref" => _requisition}, _assigns), do: :bank
  defp step(_missing, %{ksef_auth_status: :idle}), do: :ksef
  defp step(_missing, %{bank_accounts: [], bank_pending?: false}), do: :bank
  defp step(_missing, _assigns), do: :gotowe

  # GoCardless sends the owner back with the requisition as its ref, or with an error.
  defp handle_bank_return(socket, %{"ref" => requisition_id, "error" => error} = params) do
    requisition_id
    |> Finances.cancel_requisition(%{error: error, details: params["details"]},
      scope: socket.assigns.ash_scope
    )
    |> pending_requisition_handled()

    assign(socket, :bank_connection_failed?, true)
  end

  # Only a connected view is subscribed to the acceptance broadcast, so checking
  # before it exists could accept the requisition with nobody to record it.
  defp handle_bank_return(socket, %{"ref" => requisition_id}) do
    if connected?(socket) do
      requisition_id
      |> Finances.check_requisition_now(scope: socket.assigns.ash_scope)
      |> pending_requisition_handled()
    end

    assign_bank(socket)
  end

  defp handle_bank_return(socket, _params), do: socket

  # A repeated or late return finds no pending requisition, which leaves nothing to do.
  defp pending_requisition_handled({:ok, _requisition}), do: :ok

  defp pending_requisition_handled({:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}}), do: :ok

  defp assign_invoice_count(socket) do
    assign(socket, :invoice_count, Ash.count!(CostInvoice, scope: socket.assigns.ash_scope))
  end

  defp assign_bank(socket) do
    scope = socket.assigns.ash_scope

    assign(socket,
      bank_accounts: Finances.list_bank_accounts!(scope: scope),
      bank_pending?: Finances.list_requisitions!(%{status: :pending}, scope: scope) != []
    )
  end

  # Without the bank list the step still offers its skip; coming back to it tries again.
  defp assign_institutions(%{assigns: %{institutions: []}} = socket) do
    case Finances.list_institutions("pl", actor: socket.assigns.current_user) do
      {:ok, institutions} ->
        assign(socket, institutions: institutions, institutions_failed?: false)

      # The static render asks too, so only the connected one reports.
      {:error, error} ->
        if connected?(socket), do: Degradation.report(error, :bank_institutions)
        assign(socket, :institutions_failed?, true)
    end
  end

  defp assign_institutions(socket), do: socket

  defp schedule_fetch_check(socket) do
    %{ksef_auth_status: status, ksef_fetching?: fetching?, fetch_check_scheduled?: scheduled?} =
      socket.assigns

    if connected?(socket) and not scheduled? and (fetching? or status in @connecting) do
      Process.send_after(self(), :check_fetch, @fetch_check_ms)
      assign(socket, :fetch_check_scheduled?, true)
    else
      socket
    end
  end

  defp remembered_file(%{client_name: name, client_size: size}), do: %{name: name, size: size}

  # KSeF can refuse the signature after it was uploaded. The remembered file goes with
  # the refusal, so the drop zone comes back and a freshly signed file can take its place.
  defp forget_refused_upload(%{assigns: %{ksef_auth_status: :failed}} = socket),
    do: assign(socket, :ksef_uploaded_file, nil)

  defp forget_refused_upload(socket), do: socket

  defp heard_from(%{"heard_from" => value}) do
    case Enum.find(heard_from_options(), fn {_label, source} ->
           Atom.to_string(source) == value
         end) do
      {_label, source} -> %{heard_from: source}
      nil -> %{}
    end
  end

  defp heard_from(_params), do: %{}

  # ── Card content ─────────────────────────────────────────────────────

  # A connected KSeF earns the stamp; the step shows the invoices that keep arriving.
  defp ksef_stamp(%{ksef_auth_status: status}) when status in [:working, :refreshing], do: :done
  defp ksef_stamp(%{ksef_auth_status: status}) when status in @connecting, do: :connecting

  defp ksef_stamp(%{step: :ksef}), do: :active
  defp ksef_stamp(_assigns), do: :waiting

  defp bank_stamp(%{bank_accounts: [_account | _accounts]}), do: :done

  defp bank_stamp(%{bank_pending?: true}), do: :pending
  defp bank_stamp(%{step: :bank}), do: :active
  defp bank_stamp(_assigns), do: :waiting

  # Only a bank connection brings the transfers; an account added by hand does not.
  defp bank_synced?(accounts), do: Enum.any?(accounts, & &1.institution_id)

  defp all_stamped?(assigns), do: ksef_stamp(assigns) == :done and bank_stamp(assigns) == :done

  defp connect_later_hint(false = _ksef?, false = _bank?),
    do: gettext("You can connect KSeF and the bank at any time in the settings.")

  defp connect_later_hint(false, true), do: gettext("You can connect KSeF at any time in the settings.")

  defp connect_later_hint(true, false), do: gettext("You can connect the bank at any time in the settings.")

  defp connect_later_hint(true, true), do: nil

  # Stamps already on the card when the page opens stay still; only the ones
  # earned while it is open are pressed onto it.
  defp assign_stamped_on_arrival(socket) do
    stamped =
      for {stamp, true} <- [
            ksef: ksef_stamp(socket.assigns) == :done,
            bank: bank_stamp(socket.assigns) == :done
          ],
          do: stamp

    assign(socket, :stamped_on_arrival, stamped)
  end

  defp rows(organization) do
    [
      %{label: "NIP", value: format_nip(organization.nip)},
      %{label: gettext("Address"), value: organization.address},
      %{
        label: "VAT",
        value: (organization.is_vat_payer && gettext("Active VAT payer")) || gettext("Exempt from VAT")
      }
    ]
  end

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

  defp visible_institutions(institutions, query) do
    query = query |> String.trim() |> String.downcase()

    institutions
    |> Enum.filter(&(query == "" or String.contains?(String.downcase(&1.name), query)))
    |> Enum.sort_by(&popularity(String.downcase(&1.name)))
    |> Enum.take(10)
  end

  defp popularity(name), do: Enum.find_index(@popular_banks, &String.starts_with?(name, &1)) || length(@popular_banks)
end
