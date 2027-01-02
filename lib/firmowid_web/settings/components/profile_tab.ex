defmodule FirmowidWeb.Settings.Components.ProfileTab do
  @moduledoc """
  Function components for the profile settings route.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidUI.Components.UploadErrors
  import FirmowidWeb.Billing.Components.PlanNotice
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.CoreComponents

  import FirmowidWeb.Settings.Components.Helpers,
    only: [settings_section: 1, detail_row: 1, row_input: 1, present: 1]

  import FirmowidWeb.Timetracker.Components.Leave
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Settings.Components.Helpers
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders the self-profile route content.
  """
  @spec profile_tab(map()) :: Rendered.t()
  attr :current_user, :map, required: true
  attr :current_org, :map, required: true
  attr :ash_scope, :map, required: true
  attr :member_form, :map, required: true
  attr :contract_form, :map, default: nil

  attr :editing_profile_employment, :boolean, required: true
  attr :editing_profile_finance, :boolean, required: true
  attr :editing_profile_contact, :boolean, required: true
  attr :pending_contract, :map, default: nil
  attr :current_contract, :map, default: nil
  attr :signed_contract_upload, :map, default: nil

  attr :document_upload, :map,
    default: nil,
    doc: "Contract document upload, only allowed for admins viewing their own profile."

  def profile_tab(assigns) do
    ~H"""
    <div class="flex flex-col gap-8">
      <div class="space-y-14">
        <.employment_section
          current_user={@current_user}
          current_org={@current_org}
          contract_form={@contract_form}
          editing_profile_employment={@editing_profile_employment}
          pending_contract={@pending_contract}
          current_contract={@current_contract}
          signed_contract_upload={@signed_contract_upload}
          document_upload={@document_upload}
          ash_scope={@ash_scope}
        />
        <.finance_section
          current_user={@current_user}
          member_form={@member_form}
          editing_profile_finance={@editing_profile_finance}
        />
        <.contact_section
          current_user={@current_user}
          member_form={@member_form}
          editing_profile_contact={@editing_profile_contact}
        />
      </div>
    </div>
    """
  end

  @doc """
  Opens the form for a new business trip, next to the title of the business trips
  page; locked when the organization's plan has no business trips.
  """
  @spec plan_business_trip_link(map()) :: Rendered.t()
  attr :current_org, :map, required: true

  def plan_business_trip_link(assigns) do
    ~H"""
    <%= if PlanCatalog.includes?(@current_org.billing_plan, :delegations) do %>
      <.link kind="button" navigate={~p"/delegacje/dodaj"} variant="tertiary" size="small">
        <.icon name="hero-map" class="size-4" /> {gettext("Plan a business trip")}
      </.link>
    <% else %>
      <.plan_locked_button id="business-trip-plan-locked" feature={:delegations}>
        <.icon name="hero-map" class="size-4" /> {gettext("Plan a business trip")}
      </.plan_locked_button>
    <% end %>
    """
  end

  attr :current_contract, :map, required: true
  attr :current_user, :map, required: true
  attr :current_org, :map, required: true
  attr :document_upload, :map, default: nil

  defp contract_document_row(assigns) do
    assigns =
      assign(
        assigns,
        :contracts_included?,
        PlanCatalog.includes?(assigns.current_org.billing_plan, :employee_contracts)
      )

    ~H"""
    <.detail_row label={gettext("Contract")}>
      <div class="flex w-full min-w-0 items-center gap-2">
        <span :if={is_nil(@current_contract.blob_id)} class="flex-1">—</span>
        <.link
          :if={@current_contract.blob_id}
          kind="button"
          variant="outline"
          class="min-w-0 flex-1 justify-start overflow-hidden"
          size="small"
          redirect={~p"/zarzadzanie/umowy/#{@current_contract.id}"}
          download
        >
          <Lucideicons.file_text class="size-4 shrink-0" />
          <span class="flex min-w-0">
            <span class="min-w-0 truncate font-medium">Umowa_{@current_user.member.name || "pracownik"}</span>
            <span class="shrink-0 font-medium">_{@current_contract.starts_at}.pdf</span>
          </span>
        </.link>
        <form :if={@document_upload && @contracts_included?} phx-submit="upload" phx-change="upload">
          <.live_file_input
            upload={@document_upload}
            class="sr-only"
            aria-label={gettext("Upload the contract")}
          />

          <.button
            as="label"
            for={@document_upload.ref}
            type="button"
            variant="tertiary"
            size="small"
            class="h-7.5 w-8"
            aria-label={gettext("Upload the contract")}
          >
            <.icon name="hero-cloud-arrow-up" class="size-4" />
          </.button>
        </form>
        <.plan_locked_button
          :if={@document_upload && not @contracts_included?}
          id="profile-contract-plan-locked"
          feature={:employee_contracts}
          class="h-7.5 w-8"
        >
          <.icon name="hero-cloud-arrow-up" class="size-4" />
        </.plan_locked_button>
      </div>
      <.upload_error_messages
        :if={@document_upload}
        upload={@document_upload}
        not_accepted={gettext("Only PDF, DOC and DOCX files are allowed.")}
      />
    </.detail_row>
    """
  end

  attr :current_user, :map, required: true
  attr :current_org, :map, required: true
  attr :contract_form, :map, default: nil
  attr :editing_profile_employment, :boolean, required: true
  attr :pending_contract, :map, default: nil
  attr :current_contract, :map, default: nil
  attr :signed_contract_upload, :map, default: nil
  attr :document_upload, :map, default: nil
  attr :ash_scope, :map, default: nil

  defp employment_section(assigns) do
    assigns =
      assign(assigns,
        drop_parts:
          "Drag a PDF or %{choose}"
          |> gettext(choose: "__CHOOSE__")
          |> String.split("__CHOOSE__", parts: 2)
          |> List.to_tuple()
      )

    ~H"""
    <div
      :if={@pending_contract}
      id="contract-signing-box"
      data-expanded="false"
      class="group space-y-4"
    >
      <div class="flex-col gap-2 rounded-lg border border-teal-200 p-4 group-data-[expanded=false]:flex group-data-[expanded=true]:hidden">
        <h3 class="flex items-center gap-1 role-card-title text-teal-700">
          <Lucideicons.file_text class="size-4" /> {gettext("New contract")}
        </h3>
        <p class="role-body text-grey-700">
          {gettext(
            "A new contract is waiting for you. Sign it with a Trusted Profile to finalize the formalities."
          )}
        </p>
        <div class="flex items-center justify-between">
          <p class="text-sm role-secondary">
            {gettext("Sign by: %{date}", date: present_date(@pending_contract.signed_at))}
          </p>
          <.button
            type="button"
            variant="primary"
            accent="teal"
            size="small"
            phx-click={
              JS.toggle_attribute({"data-expanded", "true", "false"},
                to: "#contract-signing-box"
              )
            }
          >
            {pgettext("contract signing", "Start")}
          </.button>
        </div>
      </div>

      <div class="flex flex-col gap-3 rounded-lg border border-teal-200 p-4 group-data-[expanded=false]:hidden group-data-[expanded=true]:flex">
        <div class="flex items-center justify-between">
          <h3 class="flex items-center gap-1 role-card-title text-teal-700">
            <Lucideicons.file_text class="size-4" /> {gettext("New contract")}
          </h3>
          <p class="text-sm role-secondary">
            {gettext("Sign by: %{date}", date: present_date(@pending_contract.signed_at))}
          </p>
        </div>

        <ol class="list-decimal space-y-2 pl-4 text-sm text-grey-700">
          <li>
            <span class="pr-2">{gettext("Read the document")}</span>
            <.link
              :if={@pending_contract.blob_id}
              kind="button"
              variant="outline"
              size="small"
              redirect={~p"/zarzadzanie/umowy/#{@pending_contract.id}"}
              download
            >
              <Lucideicons.file_text class="size-4" />
              <span class="font-medium">{gettext("Contract")}</span>
            </.link>
          </li>
          <li>
            <span>{gettext("Sign the document")}</span>
            <.link
              kind="button"
              size="small"
              variant="plain"
              class="pl-0 text-teal-700"
              external="https://podpis.gov.pl/podpisz-dokument-elektronicznie/"
              target="_blank"
            >
              <span class="font-medium">{gettext("With a Trusted Profile")}</span>
              <Lucideicons.external_link class="size-4" />
            </.link>
          </li>
          <li>
            <p>{gettext("Upload the signed contract")}</p>
            <form phx-change="validate_signed_contract">
              <label
                id={"signed-contract-drop-#{@signed_contract_upload.ref}"}
                phx-drop-target={@signed_contract_upload.ref}
                phx-hook="FileUploadDragState"
                data-dragging="false"
                class={[
                  "group mt-4 flex w-full flex-col items-center justify-center gap-2 rounded-md border-dashed border-teal-200 py-6 transition-colors data-[dragging=true]:border-teal-400 data-[dragging=true]:bg-teal-100",
                  if(Enum.empty?(@signed_contract_upload.entries),
                    do: "cursor-pointer border-2 border-dashed px-10",
                    else: "bg-teal-100 px-8"
                  )
                ]}
              >
                <span
                  :if={Enum.empty?(@signed_contract_upload.entries)}
                  class="flex items-center gap-1 text-sm font-medium text-grey-700 group-data-[dragging=true]:hidden"
                >
                  {elem(@drop_parts, 0)}<span class="text-teal-700">{gettext("Choose a file")}</span>{elem(
                    @drop_parts,
                    1
                  )}
                </span>
                <span
                  :if={Enum.empty?(@signed_contract_upload.entries)}
                  class="hidden text-teal-700 group-data-[dragging=true]:flex"
                >
                  {gettext("Drop the file")}
                </span>
                <.live_file_input upload={@signed_contract_upload} class="sr-only" />

                <div
                  :for={entry <- @signed_contract_upload.entries}
                  class="z-10 w-full text-sm text-teal-700"
                >
                  <div class="flex items-center justify-between">
                    <span class="flex min-w-0 items-center gap-1 truncate font-medium"><Lucideicons.file_text class="size-4" /> {entry.client_name}</span>
                    <span :if={!entry.done?} class="shrink-0 tabular-nums">{entry.progress}%</span>
                    <.button
                      variant="unstyled"
                      type="button"
                      class="shrink-0 text-grey-500 hover:text-grey-700"
                      phx-click="cancel_signed_contract"
                      phx-value-ref={entry.ref}
                      aria-label={gettext("Remove selected file")}
                    >
                      <Lucideicons.x class="size-4" />
                    </.button>
                  </div>
                </div>
              </label>
            </form>
            <p
              :for={error <- upload_errors(@signed_contract_upload)}
              class="mt-2 role-body text-brick-600"
            >
              {upload_error_to_string(error)}
            </p>
          </li>
        </ol>
        <div class="mt-1 flex w-fit gap-3 self-end">
          <.button
            type="button"
            variant="ghost"
            size="small"
            phx-click={
              JS.toggle_attribute({"data-expanded", "true", "false"},
                to: "#contract-signing-box"
              )
            }
          >
            {gettext("Come back later")}
          </.button>
          <.button
            type="button"
            accent="teal"
            size="small"
            phx-click="submit_signed_contract"
            phx-disable-with={gettext("Uploading...")}
            disabled={contract_upload_submit_disabled?(@signed_contract_upload)}
          >
            {gettext("Upload contract")}
          </.button>
        </div>
      </div>
    </div>

    <.settings_section
      title={gettext("Employment information")}
      action={
        if(!@editing_profile_employment and can_edit_contract?(@current_contract, @ash_scope),
          do: "toggle_editing_profile_employment"
        )
      }
      action_label={gettext("Edit employment information")}
    >
      <%= if @editing_profile_employment do %>
        <div class="space-y-2">
          <.contract_document_row
            :if={@current_contract}
            current_contract={@current_contract}
            current_user={@current_user}
            current_org={@current_org}
            document_upload={@document_upload}
          />

          <.form
            for={@contract_form}
            phx-submit="save_contract_employment"
            class="mt-2 space-y-4"
          >
            <div class="space-y-2 **:data-field-error:pbe-1">
              <.row_input field={@contract_form[:position]} label={gettext("Position")} type="text" />
              <Helpers.settings_field
                label={gettext("Contract type")}
                layout={:row}
                block_class="flex items-center"
                for={@contract_form[:contract_type].id}
              >
                <.input
                  type="select"
                  field={@contract_form[:contract_type]}
                  options={[
                    {gettext("Employment contract"), :uop},
                    {"B2B", :b2b},
                    {gettext("Contract of mandate"), :uz},
                    {gettext("Contract for specific work"), :uod}
                  ]}
                  container_class="w-full"
                />
              </Helpers.settings_field>
              <.row_input
                field={@contract_form[:starts_at]}
                label={gettext("Valid from")}
                type="date"
              />
            </div>

            <div class="flex w-full justify-end gap-3">
              <.button
                type="button"
                variant="ghost"
                size="small"
                phx-click="toggle_editing_profile_employment"
              >
                {gettext("Cancel")}
              </.button>

              <.button type="submit" variant="success" size="small">
                {gettext("Save")}
              </.button>
            </div>
          </.form>
        </div>
      <% else %>
        <div class="space-y-2">
          <.contract_document_row
            :if={@current_contract}
            current_contract={@current_contract}
            current_user={@current_user}
            current_org={@current_org}
            document_upload={@document_upload}
          />
          <.detail_row label={gettext("Position")}>
            {present(@current_contract && @current_contract.position)}
          </.detail_row>
          <.detail_row label={gettext("Contract type")}>
            {format_contract_type(@current_contract && @current_contract.contract_type)}
          </.detail_row>
          <.detail_row label={gettext("Valid from")}>
            {present_date(@current_contract && @current_contract.starts_at)}
          </.detail_row>
        </div>
      <% end %>
    </.settings_section>
    """
  end

  attr :current_user, :map, required: true
  attr :member_form, :map, required: true
  attr :editing_profile_finance, :boolean, required: true

  defp finance_section(assigns) do
    ~H"""
    <.settings_section
      title={gettext("Finances")}
      action={if(!@editing_profile_finance, do: "toggle_editing_profile_finance")}
      action_label={gettext("Edit finances")}
    >
      <%= if @editing_profile_finance do %>
        <.form for={@member_form} phx-submit="save_profile_finance" class="space-y-4">
          <div class="space-y-2">
            <.row_input
              field={@member_form[:bank_account_number]}
              label={gettext("Account number")}
              label_class="self-baseline mt-2"
              type="text"
            />
          </div>

          <div class="flex w-full justify-end gap-3">
            <.button
              type="button"
              variant="ghost"
              phx-click="toggle_editing_profile_finance"
              size="small"
            >
              {gettext("Cancel")}
            </.button>
            <.button type="submit" variant="success" size="small">
              {gettext("Save")}
            </.button>
          </div>
        </.form>
      <% else %>
        <div class="w-full space-y-2">
          <.detail_row label={gettext("Account number")}>
            <p class="text-nowrap">{present(@current_user.member.bank_account_number)}</p>
          </.detail_row>
        </div>
      <% end %>
    </.settings_section>
    """
  end

  attr :current_user, :map, required: true
  attr :member_form, :map, required: true
  attr :editing_profile_contact, :boolean, required: true

  defp contact_section(assigns) do
    ~H"""
    <.settings_section
      title={gettext("Contact details")}
      action={if(!@editing_profile_contact, do: "toggle_editing_profile_contact")}
      action_label={gettext("Edit contact details")}
    >
      <%= if @editing_profile_contact do %>
        <.form
          for={@member_form}
          phx-submit="save_profile_contact"
          phx-change="validate_profile_contact"
          class="space-y-4"
        >
          <div class="space-y-2 **:data-field-error:pbe-1">
            <.row_input field={@member_form[:phone]} label={gettext("Phone number")} type="tel" />
            <.row_input field={@member_form[:slack_url]} label="Slack" type="url" />
            <.row_input
              field={@member_form[:residence_address]}
              label={gettext("Residential address")}
              type="textarea"
              label_class="pt-1.5 self-start"
            />

            <Helpers.settings_field
              label_class="max-w-56 ml-auto"
              label={gettext("The correspondence address is the same as the residential address")}
              layout={:row}
              block_class="flex items-center"
              for={@member_form[:is_same_correspondence_address].id}
            >
              <.switch
                field={@member_form[:is_same_correspondence_address]}
                class="w-12"
                color="teal"
              />
            </Helpers.settings_field>

            <%= if not Phoenix.HTML.Form.normalize_value("switch", @member_form[:is_same_correspondence_address].value) do %>
              <.row_input
                field={@member_form[:correspondence_address]}
                label={gettext("Correspondence address")}
                type="textarea"
                label_class="pt-1.5 self-start"
              />
            <% end %>
          </div>

          <div class="flex w-full justify-end gap-3">
            <.button
              type="button"
              variant="ghost"
              size="small"
              phx-click="toggle_editing_profile_contact"
            >
              {gettext("Cancel")}
            </.button>
            <.button type="submit" variant="success" size="small">
              {gettext("Save")}
            </.button>
          </div>
        </.form>
      <% else %>
        <div class="w-full space-y-2">
          <.detail_row label={gettext("Phone number")}>
            {present(@current_user.member.phone)}
          </.detail_row>
          <.detail_row label="Slack">
            <span :if={slack_present?(@current_user.member)}>{present_slack(@current_user.member)}</span>
            <span :if={!slack_present?(@current_user.member)}>—</span>
          </.detail_row>
          <.detail_row label={gettext("Residential address")}>
            {present(@current_user.member.residence_address)}
          </.detail_row>
          <.detail_row
            :if={@current_user.member.correspondence_address not in [nil, ""]}
            label={gettext("Correspondence address")}
          >
            {present(@current_user.member.correspondence_address)}
          </.detail_row>
        </div>
      <% end %>
    </.settings_section>
    """
  end

  attr :current_org, :map, required: true
  attr :leave_requests, :list, required: true
  attr :leave_request_form, :map, required: true
  attr :leave_request_upload, :map, required: true
  attr :leave_search, :string, required: true
  attr :leave_days, :integer, required: true

  @doc """
  The member's absence requests in a table, with a way to submit one.
  """
  @spec leave_section(map()) :: Rendered.t()
  def leave_section(assigns) do
    assigns =
      assigns
      |> assign(
        :filtered_leave_requests,
        LeavePresentation.filter_by_search(assigns.leave_requests, assigns.leave_search)
      )
      |> assign(
        :can_request_leave?,
        PlanCatalog.includes?(assigns.current_org.billing_plan, :leave_requests)
      )
      |> assign(
        :requested_days,
        LeavePresentation.count_days(
          assigns.leave_request_form[:starts_on].value,
          assigns.leave_request_form[:ends_on].value
        )
      )

    ~H"""
    <section class="flex flex-col gap-6">
      <div class="flex flex-wrap items-end justify-between gap-x-3 gap-y-4">
        <.leave_days_used leave_days={@leave_days} />
        <%!-- On a phone the actions fill the row: the request button takes what the search leaves. --%>
        <div class="flex items-center gap-3 max-md:w-full">
          <form class="flex gap-4" phx-submit="search_leave_requests">
            <div
              id="profile-leave-search-container"
              data-expanded={to_string(@leave_search != "")}
              class="group flex items-center justify-center rounded-lg transition-shadow data-[expanded=true]:bg-grey-200 data-[expanded=true]:focus-within:ring-2"
            >
              <.input
                type="text"
                name="szukaj"
                value={@leave_search}
                placeholder={gettext("Search requests")}
                phx-change="search_leave_requests"
                phx-debounce="300"
                input_class="py-0 px-1 bg-transparent! border-none"
                class="group w-0 border-transparent px-0 opacity-0 transition-[width,opacity,padding] duration-200 ease-in-out group-data-[expanded=true]:w-42 group-data-[expanded=true]:px-2 group-data-[expanded=true]:opacity-100 focus:border-none focus:ring-0 focus:outline-hidden lg:group-data-[expanded=true]:w-56"
              />
              <.button
                type="button"
                size="small"
                variant="outline"
                class="py-2 group-data-[expanded=true]:rounded-r-lg max-md:size-10"
                phx-click={
                  JS.toggle_attribute({"data-expanded", "true", "false"},
                    to: "#profile-leave-search-container"
                  )
                  |> JS.focus(to: "#profile-leave-search-container input")
                }
              >
                <Lucideicons.search />
              </.button>
            </div>
          </form>
          <.button
            :if={@can_request_leave?}
            type="button"
            variant="tertiary"
            size="small"
            phx-click={show_modal("leave-request-modal")}
            class="py-1.75 max-md:h-10 max-md:flex-1 max-md:text-base"
          >
            <.icon name="hero-paper-airplane" class="size-4" /> {gettext("Submit a request")}
          </.button>
          <.plan_locked_button
            :if={not @can_request_leave?}
            id="leave-request-plan-locked"
            feature={:leave_requests}
            class="py-1.75 max-md:h-10 max-md:flex-1 max-md:text-base"
          >
            <.icon name="hero-paper-airplane" class="size-4" /> {gettext("Submit a request")}
          </.plan_locked_button>
        </div>
      </div>
      <.leave_requests_table requests={@filtered_leave_requests} />

      <.modal :if={@can_request_leave?} id="leave-request-modal" class="max-w-xl">
        <:header>
          <h2 class="text-xl font-medium">
            {gettext("Absence request")}
          </h2>
        </:header>
        <.form
          for={@leave_request_form}
          id="leave-request-form"
          phx-submit="create_leave_request"
          phx-change="validate_leave_request_attachment"
          class="space-y-8"
        >
          <div>
            <p class="mb-2 role-label">
              {gettext("Type of absence:")}
            </p>
            <div class="flex flex-wrap gap-2">
              <%!-- TODO(design-review): provisional (DSL migration): unselected chips now borderless,
                grey-700 text (before: grey-200 border, grey-900). Alternative: drop the classes. --%>
              <.button
                :for={reason <- leave_reasons()}
                type="button"
                variant="outline"
                size="small"
                phx-click="select_leave_reason"
                data-active={to_string(@leave_request_form[:reason].value) == to_string(reason)}
                phx-value-reason={reason}
                class="inline-flex items-center gap-2 rounded-2xl! border-grey-100 bg-grey-100 px-4 py-1 text-sm text-grey-700 transition data-active:border-rust-200 data-active:bg-rust-200 data-active:text-rust-700"
              >
                {String.downcase(LeavePresentation.reason_label(reason, :short))}
                <.reason_icon reason={reason} />
              </.button>
            </div>
            <.input
              type="hidden"
              name="leave_request[reason]"
              value={@leave_request_form[:reason].value}
            />
          </div>
          <div>
            <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <.label
                for={@leave_request_form[:starts_on].id}
                class="flex items-baseline gap-2 role-label"
              >
                {gettext("From:")}
                <.input field={@leave_request_form[:starts_on]} type="date" />
              </.label>
              <.label
                for={@leave_request_form[:ends_on].id}
                class="flex items-baseline gap-2 role-label"
              >
                {gettext("To:")}
                <.input field={@leave_request_form[:ends_on]} type="date" />
              </.label>
            </div>
            <%!-- Stays empty until both dates make a range, so a screen reader announces each change. --%>
            <p class="mt-2 min-h-5 text-sm role-secondary" aria-live="polite">
              {requested_days_text(@requested_days)}
            </p>
          </div>
          <div>
            <.label
              for={@leave_request_form[:note].id}
              class="flex flex-col gap-2 role-label"
            >
              {gettext("Additional information:")}
              <.input
                field={@leave_request_form[:note]}
                type="textarea"
                rows="8"
                class="mb-4"
              />
            </.label>
            <.button
              as="label"
              for={@leave_request_upload.ref}
              variant="tertiary"
              size="small"
              type="button"
            >
              <.icon name="hero-cloud-arrow-up" class="size-4" /> {gettext("Upload attachment")}
              <.live_file_input upload={@leave_request_upload} class="sr-only" />
            </.button>
            <div
              :for={entry <- @leave_request_upload.entries}
              class="mt-2 space-y-1 text-sm role-secondary"
            >
              <div class="flex items-center gap-2">
                <span class="min-w-0 truncate">{entry.client_name}</span>
                <span :if={!entry.done?} class="shrink-0 tabular-nums">{entry.progress}%</span>
                <.button
                  variant="unstyled"
                  type="button"
                  class="shrink-0 text-grey-600 hover:text-grey-700"
                  phx-click="cancel_leave_request_attachment"
                  phx-value-ref={entry.ref}
                >
                  {gettext("Delete")}
                </.button>
              </div>
              <p
                :for={error <- upload_errors(@leave_request_upload, entry)}
                class="role-body text-brick-600"
              >
                {leave_upload_error_to_string(error)}
              </p>
            </div>
            <p
              :for={error <- upload_errors(@leave_request_upload)}
              class="mt-2 role-body text-brick-600"
            >
              {leave_upload_error_to_string(error)}
            </p>
          </div>
          <div class="flex justify-end">
            <.button
              type="submit"
              variant="primary"
              size="big"
              phx-disable-with={gettext("Sending...")}
              disabled={leave_attachment_submit_disabled?(@leave_request_upload)}
            >
              {gettext("Send")}
            </.button>
          </div>
        </.form>
      </.modal>
    </section>
    """
  end

  defp requested_days_text(nil), do: nil

  defp requested_days_text({days, 0}), do: ngettext("%{count} day (Mon–Fri)", "%{count} days (Mon–Fri)", days)

  defp requested_days_text({days, holidays}) do
    requested_days_text({days, 0}) <>
      ", " <>
      ngettext(
        "including %{count} public holiday",
        "including %{count} public holidays",
        holidays
      )
  end

  attr :leave_days, :integer, required: true

  defp leave_days_used(assigns) do
    ~H"""
    <div class="flex flex-col gap-1">
      <p class="role-label">{pgettext("leave days", "Used this year:")}</p>
      <p class="role-figure-main text-grey-900">
        {ngettext("%{count} day", "%{count} days", @leave_days)}
      </p>
    </div>
    """
  end

  attr :requests, :list, required: true

  # The absences page lists the requests in a table whose rows stack on a phone.
  defp leave_requests_table(assigns) do
    ~H"""
    <table :if={@requests != []} class="w-full table-fixed text-start max-md:block">
      <col />
      <col class="w-36" />
      <col class="w-36" />
      <thead class="max-md:hidden">
        <tr class="border-be border-grey-100">
          <th scope="col" class={leave_header_styles()}>{gettext("Type")}</th>
          <th scope="col" class={leave_header_styles()}>{gettext("Period")}</th>
          <th scope="col" class={leave_header_styles()}>{gettext("Status")}</th>
        </tr>
      </thead>
      <tbody class="divide-y divide-grey-100 max-md:block">
        <tr
          :for={request <- @requests}
          class="max-md:flex max-md:flex-wrap max-md:items-center max-md:gap-x-3 max-md:gap-y-2 max-md:py-3"
        >
          <td class="py-3 pe-4 max-md:basis-full max-md:p-0">
            <div class="flex min-w-0 items-center gap-3">
              <span class="flex size-6.5 shrink-0 items-center justify-center rounded bg-grey-100 text-grey-700">
                <.reason_icon reason={request.reason} />
              </span>
              <span class="truncate">{LeavePresentation.reason_label(request.reason, :short)}</span>
            </div>
          </td>
          <td class="py-3 pe-4 role-amount max-md:p-0">
            {LeavePresentation.format_range(request.starts_on, request.ends_on)}
          </td>
          <td class="py-3 max-md:ms-auto max-md:p-0">
            <.badge class={leave_status_badge_styles(request.status)}>
              {LeavePresentation.status_label(request.status)}
            </.badge>
          </td>
        </tr>
      </tbody>
    </table>
    <p :if={@requests == []} class="text-sm role-secondary">{gettext("No absence requests.")}</p>
    """
  end

  # The same header style as the list of business trips.
  defp leave_header_styles, do: "role-table-header pbe-3 pe-4 text-start"

  defp leave_status_badge_styles(status), do: LeavePresentation.status_badge_styles(status)

  defp present_date(nil), do: "—"
  defp present_date(value), do: TimeFormatter.format_date(value)

  defp present_slack(%{slack_url: slack_url}) when slack_url in [nil, ""], do: nil

  defp present_slack(%{slack_url: slack_url}), do: String.replace_prefix(slack_url, "https://", "")

  defp slack_present?(%{slack_url: slack_url}) when slack_url in [nil, ""], do: false
  defp slack_present?(_user), do: true

  defp leave_attachment_submit_disabled?(upload) do
    Enum.any?(upload.entries, &(not &1.done?)) or upload_errors(upload) != []
  end

  defp contract_upload_submit_disabled?(upload) do
    upload.entries == [] or Enum.any?(upload.entries, &(not &1.done?)) or
      upload_errors(upload) != []
  end

  defp leave_upload_error_to_string(:too_large), do: gettext("The file is too large (max 10 MB).")
  defp leave_upload_error_to_string(:too_many_files), do: gettext("You can upload only one file.")

  defp leave_upload_error_to_string(:not_accepted), do: gettext("PDF files and images (JPG, JPEG, PNG) are allowed.")

  defp leave_upload_error_to_string(other), do: gettext("Upload error: %{error}", error: inspect(other))

  # TODO: Branch on employment contract (UoP leave vs absence reasons).
  defp leave_reasons, do: [:indisposition, :rest, :other]

  defp upload_error_to_string(:too_large), do: gettext("The file is too large (max 10 MB).")
  defp upload_error_to_string(:too_many_files), do: gettext("You can upload only one file.")
  defp upload_error_to_string(:not_accepted), do: gettext("Only PDF files are allowed.")
  defp upload_error_to_string(other), do: gettext("Upload error: %{error}", error: inspect(other))

  defp format_contract_type(nil), do: gettext("Unspecified")
  defp format_contract_type(:uop), do: gettext("Employment contract")
  defp format_contract_type(:b2b), do: "B2B"
  defp format_contract_type(:uz), do: gettext("Contract of mandate")
  defp format_contract_type(:uod), do: gettext("Contract for specific work")

  defp can_edit_contract?(nil, _scope), do: false

  defp can_edit_contract?(contract, scope) do
    contract
    |> Ash.Changeset.for_update(:update, %{}, scope: scope)
    |> Ash.can?(scope)
  end
end
