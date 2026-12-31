defmodule FirmowidWeb.Management.Components.EmployeePayoutDetails do
  @moduledoc "LiveComponent with an employee's bank account, current hourly rate and rate history."
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import FirmowidWeb.Management.Components.Card

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Core
  alias Firmowid.Payroll
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Management.Components.EmployeeMonthlyPayout

  @fields ~w(hourly_rate bank_account_number)

  @doc "Makes the card show the member and their rates again after they changed elsewhere."
  @spec refetch(struct(), Firmowid.Scope.t()) :: :ok
  def refetch(member, scope) do
    Phoenix.LiveView.send_update(__MODULE__,
      id: "employee-payout-details-#{member.id}",
      member: member,
      scope: scope
    )

    :ok
  end

  @impl true
  def mount(socket), do: {:ok, socket |> attach_access_hook(:scope) |> reset_editor(false)}

  @impl true
  def update(assigns, socket), do: {:ok, socket |> assign(assigns) |> assign_salaries() |> assign_form()}

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <.card class="relative z-10" dimmed={@member.archived_at}>
        <.card_header>
          {gettext("Transfer details")}
          <:actions>
            <.card_edit_actions
              :if={is_nil(@member.archived_at)}
              editing={@editing}
              form="payout-form"
              toggle_event="toggle_payout_editor"
              target={@myself}
              edit_label={gettext("Edit transfer details")}
            />
          </:actions>
        </.card_header>

        <.form
          id="payout-form"
          for={@form}
          phx-target={@myself}
          phx-change="change_payout"
          phx-submit="save_payout"
          class="@container"
        >
          <div class="grid grid-cols-1 gap-4 @md:grid-cols-2">
            <.user_card_info
              label={gettext("Bank account number")}
              for={@form[:bank_account_number].id}
            >
              <%= if @editing do %>
                <.input
                  field={@form[:bank_account_number]}
                  type="text"
                  class="w-full"
                />
              <% else %>
                <span :if={@member.bank_account_number not in [nil, ""]} class="min-w-0 break-all">
                  {@member.bank_account_number}
                </span>
                <.missing_value :if={@member.bank_account_number in [nil, ""]} />
              <% end %>
            </.user_card_info>
            <div class={[
              "flex justify-between gap-4",
              if(@editing, do: "items-start", else: "items-end")
            ]}>
              <%= if @editing do %>
                <.user_card_info
                  label={gettext("New rate")}
                  for={@form[:hourly_rate].id}
                  class="text-nowrap"
                >
                  <div class="flex items-center gap-2">
                    <.input
                      field={@form[:hourly_rate]}
                      type="number"
                      step="0.01"
                      min="0"
                      input_class="max-w-20 text-right"
                    />
                    <p>{gettext("PLN/h")}</p>
                  </div>
                </.user_card_info>
              <% else %>
                <.user_card_info label={pgettext("hourly rate", "Rate")} class="text-nowrap">
                  <div class="min-h-8.5">
                    <.missing_value :if={is_nil(@hourly_rate)} />
                    <span :if={@hourly_rate}>
                      {gettext("%{amount}/h",
                        amount:
                          Money.new(:PLN, @hourly_rate)
                          |> Money.to_string!(no_fraction_if_integer: true)
                      )}
                    </span>
                  </div>
                </.user_card_info>
                <.button
                  type="button"
                  variant="outline"
                  size="small"
                  phx-click={show_modal("salary-history-modal")}
                  disabled={Enum.empty?(@salary_history)}
                  class="self-center"
                >
                  {gettext("Rate history")}
                </.button>
              <% end %>
            </div>
          </div>
        </.form>
        <p :if={@member.bank_account_imported_on && !@editing} class="text-sm role-secondary">
          {gettext("Updated from a document on %{date}",
            date: TimeFormatter.format_date(@member.bank_account_imported_on)
          )}
        </p>
      </.card>

      <.modal id="salary-history-modal">
        <:header>
          <h2 class="text-xl font-medium">{gettext("Rate history")}</h2>
        </:header>
        <div class="flex scrollbar-card max-h-[400px] flex-col gap-2 divide-grey-100 overflow-y-auto">
          <%= if Enum.empty?(@salary_history) do %>
            <p class="text-grey-700">{gettext("No data")}</p>
          <% else %>
            <div :for={salary <- @salary_history} class="flex items-end gap-2">
              <span>
                {gettext("%{amount}/h",
                  amount:
                    :PLN
                    |> Money.new(salary.hourly_rate)
                    |> Money.to_string!(no_fraction_if_integer: true)
                )}
              </span>
              <span class="text-sm role-secondary">
                ({TimeFormatter.format_date(salary.starts_at)} - {if salary.ends_at,
                  do: TimeFormatter.format_date(salary.ends_at),
                  else: pgettext("salary period end", "present")})
              </span>
            </div>
          <% end %>
        </div>
      </.modal>
    </div>
    """
  end

  @impl true
  def handle_event("toggle_payout_editor", _params, socket) do
    {:noreply, socket |> reset_editor(not socket.assigns.editing) |> assign_form()}
  end

  def handle_event("change_payout", %{"_target" => [field]} = params, socket) when field in @fields do
    typed =
      if params[field] == stored_values(socket.assigns)[field],
        do: Map.delete(socket.assigns.typed, field),
        else: Map.put(socket.assigns.typed, field, params[field])

    errors = Keyword.delete(socket.assigns.errors, String.to_existing_atom(field))

    {:noreply, socket |> assign(typed: typed, errors: errors) |> assign_form()}
  end

  def handle_event("change_payout", _params, socket), do: {:noreply, socket}

  # The rate and the account are saved together or not at all; a refusal keeps the editor
  # open with what was typed.
  def handle_event("save_payout", params, socket) do
    %{member: member, scope: scope} = socket.assigns
    changes = params |> Map.take(@fields) |> Map.filter(&edited?(socket.assigns, &1))
    # A document may have replaced the account since the card got the member.
    member = Ash.reload!(member, scope: scope)

    case save_changes(member, changes, scope) do
      {:ok, member} ->
        send(self(), {:employee_updated, member})
        EmployeeMonthlyPayout.refetch(member.id)

        {:noreply,
         socket
         |> assign(:member, member)
         |> assign_salaries()
         |> reset_editor(false)
         |> assign_form()}

      {:error, error} ->
        {:noreply, socket |> assign(:typed, changes) |> refuse(error)}
    end
  end

  defp reset_editor(socket, editing?), do: assign(socket, editing: editing?, typed: %{}, shown: %{}, errors: [])

  # Only what the admin changed is written, so that an untouched field never puts back a value
  # that a document has replaced meanwhile. A field holding a value it was filled with, and
  # never typed in, is untouched.
  defp edited?(%{typed: typed, shown: shown}, {field, value}),
    do: Map.has_key?(typed, field) or value not in Map.get(shown, field, [])

  defp save_changes(member, changes, scope) do
    account =
      for {"bank_account_number", number} <- changes,
          into: %{},
          do: {:bank_account_number, number}

    case changes do
      %{"hourly_rate" => rate} -> save_rate(member, rate, account, scope)
      _ -> save_bank_account(member, account, scope)
    end
  end

  # The account goes with the rate, so that a refused number leaves the rate unsaved too.
  defp save_rate(member, rate, account, scope) do
    attributes = Map.merge(account, %{member_id: member.id, hourly_rate: rate})

    case Payroll.create_salary(attributes, scope: scope) do
      {:ok, %{member: saved}} when map_size(account) > 0 -> {:ok, saved}
      # Saving the card confirms the account also when its number was not touched.
      {:ok, _salary} -> save_bank_account(member, account, scope)
      {:error, error} -> {:error, error}
    end
  end

  # The error carries the path the rate's action gives it, so both ways refuse alike.
  defp save_bank_account(member, account, scope) do
    opts = [scope: scope, private_arguments: %{bank_account_checked?: true}]

    case Core.update_member_profile(member, account, opts) do
      {:ok, member} ->
        {:ok, member}

      {:error, %{errors: errors} = error} ->
        {:error, %{error | errors: Enum.map(errors, &%{&1 | path: [:member | &1.path]})}}
    end
  end

  # A refused account number says why under its field, with the validation's own message.
  defp refuse(socket, %{errors: [%InvalidAttribute{path: [:member | _], field: :bank_account_number} = invalid | _]}) do
    socket
    |> assign(:errors, bank_account_number: {invalid.message, invalid.vars})
    |> assign_form()
  end

  defp refuse(socket, error) do
    LiveToast.send_toast(:error, refusal_message(error))
    socket |> assign(:errors, []) |> assign_form()
  end

  defp assign_salaries(socket) do
    %{member: member, scope: scope} = socket.assigns

    hourly_rate =
      %{member_id: member.id, active_at: Date.utc_today()}
      |> Payroll.list_salaries!(scope: scope)
      |> case do
        [] -> nil
        [salary | _] -> salary.hourly_rate
      end

    socket
    |> assign(:hourly_rate, hourly_rate)
    |> assign(
      :salary_history,
      Payroll.list_salaries!(%{member_id: member.id}, scope: scope, load: [:ends_at])
    )
  end

  # The rate is saved first, so an error without the member's path means the account was not tried.
  defp refusal_message(%{errors: [%{path: [:member | _]} | _]}),
    do: gettext("Could not save the bank account number. Try again.")

  defp refusal_message(_error), do: gettext("Could not save the rate. Try again.")

  # The stored values, with what the admin typed over them. A document or another card may
  # change the stored ones while the editor is open.
  defp assign_form(socket) do
    %{typed: typed, errors: errors, shown: shown} = socket.assigns
    stored = stored_values(socket.assigns)

    shown =
      Map.new(stored, fn {field, value} ->
        {field, Enum.uniq([value | Map.get(shown, field, [])])}
      end)

    assign(socket, shown: shown, form: to_form(Map.merge(stored, typed), errors: errors))
  end

  defp stored_values(%{hourly_rate: hourly_rate, member: member}) do
    %{
      "hourly_rate" => if(hourly_rate, do: Decimal.to_string(hourly_rate, :normal), else: ""),
      "bank_account_number" => member.bank_account_number || ""
    }
  end
end
