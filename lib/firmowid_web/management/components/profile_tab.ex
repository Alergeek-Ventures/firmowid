defmodule FirmowidWeb.Management.Components.ProfileTab do
  @moduledoc "LiveComponent for displaying employee profile information."
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Link
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import FirmowidWeb.Management.Components.Card
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Payroll
  alias Firmowid.Payroll.PayoutQuestions
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary.Calculations.MonthlyPayout, as: Calculation
  alias Firmowid.TimeFormatter
  alias FirmowidUI.Components.Button
  alias FirmowidWeb.Management.Components.EmployeeMonthlyPayout
  alias FirmowidWeb.Management.Components.EmployeePayoutDetails

  @doc "The id of the tab of one member, so that an open form never passes to another."
  @spec dom_id(Ash.UUID.t()) :: String.t()
  def dom_id(member_id), do: "profile-tab-#{member_id}"

  @impl true
  def mount(socket) do
    {:ok, attach_access_hook(socket, :scope)}
  end

  @impl true
  def update(assigns, socket) do
    # `send_update/3` passes only the new assigns; the employee view's refetch
    # after contract processing has neither the member nor the scope.
    refetch? = Map.has_key?(assigns, :refetch)
    socket = assign(socket, Map.delete(assigns, :refetch))

    socket =
      socket
      |> assign_new(:editing_contract, fn -> false end)
      |> assign_new(:adding_contract, fn -> nil end)
      |> assign_new(:identity_form, fn -> nil end)
      |> assign_records()

    if refetch?, do: EmployeeMonthlyPayout.refetch(socket.assigns.member.id)

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex min-w-0 flex-col gap-6">
      <.live_component
        module={EmployeeMonthlyPayout}
        id={EmployeeMonthlyPayout.dom_id(@member.id)}
        member={@member}
        month={@month}
        scope={@scope}
      />

      <.live_component
        module={EmployeePayoutDetails}
        id={"employee-payout-details-#{@member.id}"}
        member={@member}
        scope={@scope}
      />

      <div class="grid grid-cols-[repeat(auto-fit,minmax(min(100%,20rem),1fr))] items-start gap-6">
        <.contract_card
          member={@member}
          contract={if @editing_contract, do: @contract_form.source.data, else: @contract}
          form={@contract_form}
          editing={@editing_contract}
          adding={@adding_contract}
          rated={@rated?}
          target={@myself}
        />

        <.live_component
          module={FirmowidWeb.Management.Components.EmployeeTaxDetails}
          id={"employee-tax-details-#{@member.id}"}
          member_id={@member.id}
          scope={@scope}
          contract_type={@contract && @contract.contract_type}
          archived={not is_nil(@member.archived_at)}
        />
      </div>

      <.employee_data_card
        member={@member}
        form={@identity_form}
        birthday_needed={@birthday_needed?}
        target={@myself}
      />
    </div>
    """
  end

  attr :member, :any, required: true
  attr :contract, :any, required: true
  attr :form, :any, required: true
  attr :editing, :boolean, required: true
  attr :adding, :any, required: true
  attr :rated, :boolean, required: true
  attr :target, :any, required: true

  defp contract_card(assigns) do
    ~H"""
    <div id="employee-contract" class="min-w-0">
      <.card class="h-full" dimmed={@member.archived_at}>
        <.card_header>
          {gettext("Contract")}
          <:actions>
            <.card_edit_actions
              :if={@contract && !@adding && is_nil(@member.archived_at)}
              editing={@editing}
              form="contract-form"
              toggle_event="toggle_contract_editor"
              target={@target}
              edit_label={gettext("Edit employment details")}
            />
          </:actions>
        </.card_header>

        <%= cond do %>
          <% @adding -> %>
            <.add_contract_form form={@adding} rated={@rated} target={@target} />
          <% is_nil(@contract) -> %>
            <div class="flex flex-col items-start gap-3">
              <p class="role-body"><.missing_value /></p>
              <Button.button
                :if={is_nil(@member.archived_at)}
                type="button"
                variant="outline"
                size="small"
                phx-click="add_contract"
                phx-target={@target}
              >
                {gettext("Add contract")}
              </Button.button>
            </div>
          <% true -> %>
            <.form
              id="contract-form"
              for={@form}
              phx-change="change_contract"
              phx-target={@target}
              phx-submit="save_contract_employment"
            >
              <div class="flex flex-col gap-4">
                <%= if @editing do %>
                  <.contract_fields form={@form} contract={@contract} />
                <% else %>
                  <.contract_rows contract={@contract} />
                <% end %>
              </div>
            </.form>
        <% end %>
      </.card>
    </div>
    """
  end

  attr :form, :any, required: true
  attr :contract, :any, required: true

  defp contract_fields(assigns) do
    ~H"""
    <.user_card_info label={gettext("Contract type")} for={@form[:contract_type].id}>
      <.input
        field={@form[:contract_type]}
        container_class="w-full"
        type="select"
        options={type_options(@contract.contract_type)}
      />
    </.user_card_info>
    <.user_card_info label={gettext("Status")} for={@form[:status].id}>
      <.input
        field={@form[:status]}
        container_class="w-full"
        type="select"
        options={status_options(@contract)}
      />
    </.user_card_info>
    <.user_card_info label={gettext("Valid from")} for={@form[:starts_at].id}>
      <.input field={@form[:starts_at]} type="date" class="w-full" />
    </.user_card_info>
    <.user_card_info label={gettext("Position")} for={@form[:position].id}>
      <.input field={@form[:position]} class="w-full" />
    </.user_card_info>
    <.user_card_info label={gettext("Contract signing date")} for={@form[:signed_at].id}>
      <.input field={@form[:signed_at]} type="date" class="w-full" />
    </.user_card_info>
    <.user_card_info label={gettext("Payment day")} for={@form[:payout_day].id}>
      <.input field={@form[:payout_day]} type="number" min="1" max="31" step="1" />
    </.user_card_info>
    <.user_card_info label={gettext("Payment month")} for={@form[:payout_month_offset].id}>
      <.input field={@form[:payout_month_offset]} type="select" options={month_options()} />
    </.user_card_info>
    """
  end

  attr :contract, :any, required: true

  defp contract_rows(assigns) do
    ~H"""
    <.user_card_info label={gettext("Contract type")}>
      <span :if={@contract.contract_type}>{format_contract_type(@contract.contract_type)}</span>
      <.missing_value :if={is_nil(@contract.contract_type)} />
    </.user_card_info>
    <.user_card_info label={gettext("Contract status")}>
      {format_contract_status(@contract.status)}
    </.user_card_info>
    <.user_card_info label={gettext("Valid from")}>
      {present_date(@contract.starts_at)}
    </.user_card_info>
    <.user_card_info label={gettext("Position")}>
      {present(@contract.position)}
    </.user_card_info>
    <.user_card_info label={gettext("Contract signing date")}>
      {present_date(@contract.signed_at)}
      <.link
        :if={@contract.blob_id}
        kind="button"
        variant="outline"
        size="small"
        class="ml-auto"
        redirect={~p"/zarzadzanie/umowy/#{@contract.id}"}
        download
      >
        <Lucideicons.file_text class="size-4" />
        <span class="font-medium">{gettext("Contract")}</span>
      </.link>
    </.user_card_info>
    <.user_card_info label={gettext("Payment schedule")}>
      {payout_schedule(@contract)}
    </.user_card_info>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true
  attr :rated, :boolean, required: true
  attr :target, :any, required: true

  defp add_contract_form(assigns) do
    ~H"""
    <.form
      id="add-contract-form"
      for={@form}
      phx-change="change_new_contract"
      phx-submit="save_new_contract"
      phx-target={@target}
      class="flex flex-col gap-4"
    >
      <.user_card_info label={gettext("Contract type")} for={@form[:contract_type].id}>
        <.input
          field={@form[:contract_type]}
          container_class="w-full"
          type="select"
          options={type_options(nil)}
        />
      </.user_card_info>
      <.user_card_info label={gettext("Valid from")} for={@form[:starts_at].id}>
        <.input field={@form[:starts_at]} type="date" class="w-full" container_class="w-full" />
      </.user_card_info>
      <.user_card_info label={gettext("Position")} for={@form[:position].id}>
        <.input field={@form[:position]} class="w-full" container_class="w-full" />
      </.user_card_info>
      <.user_card_info label={gettext("Contract signing date")} for={@form[:signed_at].id}>
        <.input field={@form[:signed_at]} type="date" class="w-full" container_class="w-full" />
      </.user_card_info>
      <.user_card_info label={gettext("Payment day")} for={@form[:payout_day].id}>
        <.input
          field={@form[:payout_day]}
          type="number"
          min="1"
          max="31"
          step="1"
          container_class="w-full"
        />
      </.user_card_info>
      <.user_card_info label={gettext("Payment month")} for={@form[:payout_month_offset].id}>
        <.input
          field={@form[:payout_month_offset]}
          type="select"
          options={month_options()}
          container_class="w-full"
        />
      </.user_card_info>
      <.user_card_info
        :if={not @rated}
        label={pgettext("hourly rate", "Rate")}
        for={@form[:hourly_rate].id}
      >
        <.input
          field={@form[:hourly_rate]}
          type="number"
          step="0.01"
          min="0"
          input_class="max-w-28 text-right"
        />
        <span>{gettext("PLN/h")}</span>
      </.user_card_info>
      <div class="flex justify-end gap-2">
        <Button.button
          type="button"
          variant="outline"
          size="small"
          phx-click="cancel_new_contract"
          phx-target={@target}
        >
          {gettext("Cancel")}
        </Button.button>
        <Button.button type="submit" variant="special" size="small">{gettext("Save")}</Button.button>
      </div>
    </.form>
    """
  end

  attr :member, :any, required: true
  attr :form, :any, required: true, doc: "the editor of the name and birth date, while open"
  attr :birthday_needed, :boolean, required: true
  attr :target, :any, required: true

  # Only the name and the date of birth are an admin's to correct.
  defp employee_data_card(assigns) do
    ~H"""
    <div id="employee-data">
      <.card dimmed={@member.archived_at} class="pb-9">
        <.card_header>
          {gettext("Employee details")}
          <:actions>
            <.card_edit_actions
              :if={is_nil(@member.archived_at)}
              editing={not is_nil(@form)}
              form="identity-form"
              toggle_event="toggle_identity_editor"
              target={@target}
              edit_label={gettext("Edit employee details")}
            />
          </:actions>
        </.card_header>
        <div class="@container flex flex-col gap-5">
          <.form
            :if={@form}
            id="identity-form"
            for={@form}
            phx-change="change_identity"
            phx-submit="save_identity"
            phx-target={@target}
            class="grid grid-cols-1 items-start gap-5 @sm:grid-cols-2"
          >
            <.user_card_info label={gettext("Full name")} for={@form[:name].id}>
              <.input field={@form[:name]} class="w-full" container_class="w-full" />
            </.user_card_info>
            <.user_card_info label={gettext("Date of birth")} for={@form[:birthday].id}>
              <.input field={@form[:birthday]} type="date" class="w-full" container_class="w-full" />
            </.user_card_info>
          </.form>
          <div class="grid grid-cols-1 gap-5 @sm:grid-cols-2">
            <.user_card_info :if={is_nil(@form)} label={gettext("Full name")}>
              <span :if={@member.name not in [nil, ""]}>{@member.name}</span>
              <.missing_value :if={@member.name in [nil, ""]} />
            </.user_card_info>
            <.user_card_info :if={is_nil(@form)} label={gettext("Date of birth")}>
              <span :if={@member.birthday}>{present_date(@member.birthday)}</span>
              <.missing_value :if={is_nil(@member.birthday) and @birthday_needed} />
              <span :if={is_nil(@member.birthday) and not @birthday_needed}>{gettext("No data")}</span>
            </.user_card_info>
            <div class="flex flex-col gap-5">
              <.user_card_info label={gettext("Phone number")}>
                {present(@member.phone)}
              </.user_card_info>
              <.user_card_info :if={@member.user} label={gettext("Email address")}>
                <span class="min-w-0 break-all">{present(@member.user.email)}</span>
              </.user_card_info>
              <.user_card_info label="Slack">
                <span class="min-w-0 break-all">
                  {present(@member.slack_url) |> String.replace_prefix("https://", "")}
                </span>
              </.user_card_info>
            </div>
            <div class="flex flex-col gap-5">
              <.user_card_info label={gettext("Residential address")}>
                {present(@member.residence_address)}
              </.user_card_info>

              <.user_card_info
                :if={@member.correspondence_address}
                label={gettext("Correspondence address")}
              >
                {@member.correspondence_address}
              </.user_card_info>
            </div>
          </div>
        </div>
      </.card>
    </div>
    """
  end

  @impl true
  def handle_event("toggle_identity_editor", _params, socket) do
    form =
      if is_nil(socket.assigns.identity_form),
        do: identity_form(socket.assigns.member, socket.assigns.scope)

    {:noreply, assign(socket, :identity_form, form)}
  end

  def handle_event("change_identity", %{"identity" => params}, socket) do
    form = AshPhoenix.Form.validate(socket.assigns.identity_form, params, errors: false)
    {:noreply, assign(socket, :identity_form, form)}
  end

  def handle_event("save_identity", %{"identity" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.identity_form, params: params) do
      {:ok, member} ->
        # The person's card and the page title show the name.
        send(self(), {:employee_updated, member})
        {:noreply, assign(socket, :identity_form, nil)}

      {:error, form} ->
        {:noreply, assign(socket, :identity_form, form)}
    end
  end

  def handle_event("toggle_contract_editor", _params, socket) do
    {:noreply,
     socket
     |> update(:editing_contract, &(!&1))
     |> assign(:contract_form, contract_form(socket.assigns.contract, socket.assigns.scope))}
  end

  def handle_event("change_contract", %{"contract" => params}, socket) do
    form = AshPhoenix.Form.validate(socket.assigns.contract_form, params, errors: false)
    {:noreply, assign(socket, :contract_form, form)}
  end

  def handle_event("save_contract_employment", %{"contract" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.contract_form,
           params: params,
           scope: socket.assigns.scope
         ) do
      {:ok, _updated} ->
        EmployeeMonthlyPayout.refetch(socket.assigns.member.id)

        {:noreply,
         socket
         |> assign(:editing_contract, false)
         |> assign_records()}

      {:error, form} ->
        {:noreply, assign(socket, :contract_form, form)}
    end
  end

  def handle_event("add_contract", _params, socket) do
    {:noreply, assign(socket, :adding_contract, new_contract_form(socket.assigns.scope))}
  end

  def handle_event("cancel_new_contract", _params, socket) do
    {:noreply, assign(socket, :adding_contract, nil)}
  end

  def handle_event("change_new_contract", %{"new_contract" => params}, socket) do
    form =
      AshPhoenix.Form.validate(socket.assigns.adding_contract, with_member(params, socket), errors: false)

    {:noreply, assign(socket, :adding_contract, form)}
  end

  def handle_event("save_new_contract", %{"new_contract" => params}, socket) do
    %{member: member, scope: scope} = socket.assigns

    case AshPhoenix.Form.submit(socket.assigns.adding_contract,
           params: with_member(params, socket)
         ) do
      {:ok, _contract} ->
        # The contract may have brought the rate the other cards show.
        EmployeePayoutDetails.refetch(member, scope)

        EmployeeMonthlyPayout.refetch(member.id)

        {:noreply,
         socket
         |> assign(:adding_contract, nil)
         |> assign_records()}

      {:error, form} ->
        {:noreply, assign(socket, :adding_contract, form)}
    end
  end

  defp identity_form(member, scope) do
    member
    |> AshPhoenix.Form.for_update(:update_identity, domain: Core, scope: scope, as: "identity")
    |> to_form()
  end

  defp new_contract_form(scope) do
    UserEmploymentContract
    |> AshPhoenix.Form.for_create(:add_by_hand, domain: Payroll, scope: scope, as: "new_contract")
    |> to_form()
  end

  defp with_member(params, socket), do: Map.put(params, "member_id", socket.assigns.member.id)

  # The contract in force, or else the one that starts soonest, so that a contract added ahead
  # of time is in sight.
  defp assign_records(socket) do
    %{member: member, scope: scope, month: month} = socket.assigns
    facts = Calculation.load_facts([member.id], month, scope)

    %{contract: paid_under, declaration: declaration} =
      Calculation.basis(facts, member.id, facts.inputs[member.id])

    {:ok, current} = Payroll.load_current_contract(member.id, scope: scope)

    contract =
      current ||
        %{member_id: member.id}
        |> Payroll.list_employment_contracts!(scope: scope)
        |> Enum.min_by(& &1.starts_at, Date, fn -> nil end)

    # An open editor keeps what was typed, on the contract it was opened for.
    socket =
      if socket.assigns.editing_contract,
        do: socket,
        else: assign(socket, :contract_form, contract_form(contract, scope))

    socket
    |> assign(:contract, contract)
    |> assign(
      :birthday_needed?,
      PayoutQuestions.birthday_needed?(paid_under && paid_under.contract_type, declaration)
    )
    |> assign(:rated?, Payroll.list_salaries!(%{member_id: member.id}, scope: scope) != [])
  end

  defp contract_form(nil, _scope), do: nil

  defp contract_form(contract, scope) do
    contract
    |> AshPhoenix.Form.for_update(:update, domain: Payroll, scope: scope, as: "contract")
    |> to_form()
  end

  # An unknown type stays unknown until someone picks one.
  defp type_options(current) do
    blank = if is_nil(current), do: [{gettext("No information yet"), ""}], else: []

    blank ++
      [
        {gettext("Employment contract"), :uop},
        {"B2B", :b2b},
        {gettext("Contract of mandate"), :uz},
        {gettext("Contract for specific work"), :uod}
      ]
  end

  # Without a document there is nothing to sign.
  defp status_options(contract) do
    awaiting =
      if contract.blob_id, do: [{gettext("Awaiting signature"), :pending_signature}], else: []

    awaiting ++
      [
        {gettext("Signed"), :signed},
        {pgettext("contract status", "Active"), :active}
      ]
  end

  defp month_options do
    [
      {gettext("No information yet"), ""},
      {gettext("Same month"), 0},
      {gettext("Following month"), 1}
    ]
  end

  defp format_contract_type(:uop), do: gettext("Employment contract")
  defp format_contract_type(:b2b), do: "B2B"
  defp format_contract_type(:uz), do: gettext("Contract of mandate")
  defp format_contract_type(:uod), do: gettext("Contract for specific work")

  defp format_contract_status(:pending_signature), do: gettext("Awaiting signature")
  defp format_contract_status(:signed), do: gettext("Signed")
  defp format_contract_status(:active), do: pgettext("contract status", "Active")

  defp present(nil), do: "—"
  defp present(""), do: "—"
  defp present(value), do: to_string(value)

  defp present_date(nil), do: "—"
  defp present_date(%Date{} = date), do: TimeFormatter.format_date(date)

  defp payout_schedule(%{payout_day: day, payout_month_offset: 0}) when is_integer(day),
    do: gettext("Day %{day} of the same month", day: day)

  defp payout_schedule(%{payout_day: day, payout_month_offset: 1}) when is_integer(day),
    do: gettext("Day %{day} of the following month", day: day)

  defp payout_schedule(_contract), do: gettext("No information yet")
end
