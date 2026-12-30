defmodule FirmowidWeb.Management.Components.EmployeeMonthlyPayout do
  @moduledoc """
  One month's payout on the employee profile: what is missing, the form that fills it in, and
  the amount to pay once nothing is.
  """
  use FirmowidWeb, :live_component

  import FirmowidWeb.DesignSystem.Components.MonthPicker
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import FirmowidWeb.Management.Components.Card

  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Payroll.MemberPayrollInput.DropOtherYearBalances
  alias Firmowid.Payroll.PayoutQuestions
  alias Firmowid.Payroll.UserSalary.Calculations.MonthlyPayout, as: Calculation
  alias Firmowid.TimeFormatter
  alias FirmowidUI.Components.Button
  alias FirmowidWeb.Payroll.Components.MonthlyPayout
  alias Phoenix.HTML.FormField

  # Refusals caused by an answer in this form; the rest come from other records.
  @answer_reasons [
    :multiple_payments,
    :nonstandard_pay,
    :insurance_status_change,
    :ppk_transfer_timing
  ]
  @balances PayoutQuestions.balances()

  @doc "The id of the card of one member."
  @spec dom_id(Ash.UUID.t()) :: String.t()
  def dom_id(member_id), do: "employee-monthly-payout-#{member_id}"

  @doc "Makes the card read the saved records again after another card changed them."
  @spec refetch(Ash.UUID.t()) :: :ok
  def refetch(member_id) do
    Phoenix.LiveView.send_update(__MODULE__, id: dom_id(member_id), refetch: true)
    :ok
  end

  @impl true
  def mount(socket), do: {:ok, attach_access_hook(socket, :scope)}

  @impl true
  def update(%{refetch: true}, socket), do: {:ok, socket |> reload() |> assign_view()}

  def update(assigns, socket) do
    same_month? = socket.assigns[:month] == assigns.month
    socket = assign(socket, assigns)
    socket = if same_month?, do: reload(socket), else: open(socket)

    {:ok, assign_view(socket)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <.card dimmed={@member.archived_at}>
        <div class="flex flex-col gap-2">
          <%!-- Above the cover of a dimmed card, so the month of an archived member can change. --%>
          <div class="relative z-20 flex items-center gap-2">
            <.card_header>
              {gettext("Payout")}
              <:actions :if={@editable? and not @editing}>
                <.card_edit_actions
                  editing={false}
                  toggle_event="edit"
                  target={@myself}
                  edit_label={gettext("Edit payout details")}
                />
              </:actions>
            </.card_header>
            <.month_picker id="payout-month" selected_date={@month} show_on_mobile class="ml-auto" />
          </div>

          <%= case @status do %>
            <% :unsaved -> %>
            <% :no_contract -> %>
              <p class="role-body text-grey-700">
                {gettext("First add a contract. The questions about the payout depend on its type.")}
              </p>
            <% :review -> %>
              <p id="payout-status" class="text-sm text-brick-700">{gettext("Needs review")}</p>
            <% {:missing, count} -> %>
              <p id="payout-status" class="text-sm text-brick-700">
                {ngettext(
                  "%{count} piece of information is missing",
                  "%{count} pieces of information are missing",
                  count
                )}
              </p>
            <% {:ready, amount} -> %>
              <div id="payout-status" class="mt-4">
                <p class="role-label">{pgettext("net payout", "To be paid")}</p>
                <p class="mt-1 role-figure-main text-grey-900">{amount}</p>
              </div>
          <% end %>

          <p :if={@editing and @editable?} class="text-sm role-secondary">
            {gettext(
              "Applies to this month only. The details in the cards below carry over to the next months."
            )}
          </p>

          <p :for={sentence <- @sentences} class="role-body text-grey-700">{sentence}</p>
          <p :if={@document_date} class="text-sm role-secondary">
            {gettext("Updated from a document on %{date}",
              date: TimeFormatter.format_date(@document_date)
            )}
          </p>
        </div>

        <%= cond do %>
          <% @editing and @editable? -> %>
            <.payout_form
              id={@id}
              form={@form}
              target={@myself}
              asked={@asked}
              refused={@refused}
              gross_hint={@gross_hint}
              year={@year}
            />
          <% @rows != [] -> %>
            <hr class="border-grey-200" />
            <div class="@container">
              <div class="grid grid-cols-1 gap-4 @sm:grid-cols-2">
                <.user_card_info :for={row <- @rows} label={row.label}>
                  <span :if={row.value}>{row.value}</span>
                  <.missing_value :if={row.missing?} />
                </.user_card_info>
              </div>
            </div>
          <% true -> %>
        <% end %>
      </.card>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :form, Phoenix.HTML.Form, required: true
  attr :target, :any, required: true
  attr :asked, :list, required: true
  attr :refused, :list, required: true
  attr :gross_hint, :string, required: true
  attr :year, :integer, default: nil

  defp payout_form(assigns) do
    ~H"""
    <.form
      for={@form}
      id={"#{@id}-form"}
      phx-change="change"
      phx-submit="save"
      phx-target={@target}
      class="@container flex flex-col gap-6"
    >
      <%!-- Two columns only once the date status options fit in one of them on one line. --%>
      <div class="grid grid-cols-1 gap-4 @md:grid-cols-2">
        <div class="min-w-0">
          <label for={@form[:payout_date].id} class="mb-1.5 block role-label">
            {gettext("Payout date")}
          </label>
          <.input field={@form[:payout_date]} type="date" class="w-full" />
        </div>
        <div class="min-w-0">
          <p id={"#{@form[:payout_date_basis].id}-label"} class="mb-1.5 role-label">
            {pgettext("payout date", "Date status")}
          </p>
          <.choice
            field={@form[:payout_date_basis]}
            options={[
              {pgettext("payout date", "Planned"), "planned"},
              {pgettext("payout date", "Actual"), "actual"}
            ]}
          />
        </div>
        <.money_field field={@form[:gross]} label={gettext("Gross amount")} hint={@gross_hint} />
      </div>

      <hr class="border-grey-200" />

      <div class="flex flex-col gap-4">
        <.question
          :if={:single_payment in @asked}
          field={@form[:single_payment]}
          label={gettext("Is this the only payout this month?")}
          note={:multiple_payments in @refused && refusal(:multiple_payments)}
        />
        <.question
          :if={:standard_pay in @asked}
          field={@form[:benefits]}
          label={gettext("Are there any benefits, sick pay or additional deductions?")}
          note={:nonstandard_pay in @refused && refusal(:nonstandard_pay)}
        />
        <.question
          :if={:employer_ppk_income in @asked}
          field={@form[:ppk]}
          label={gettext("Did the company transfer a PPK contribution this month?")}
        >
          <div :if={@form[:ppk].value == "true"} class="mt-3 grid grid-cols-1 gap-4 @sm:grid-cols-2">
            <.money_field field={@form[:employer_ppk_income]} label={gettext("Contribution amount")} />
            <div class="min-w-0">
              <label for={@form[:employer_ppk_date].id} class="mb-1.5 block role-label">
                {pgettext("PPK contribution", "Transfer date")}
              </label>
              <.input field={@form[:employer_ppk_date]} type="date" class="w-full" />
            </div>
          </div>
          <.note :if={:ppk_transfer_timing in @refused}>{refusal(:ppk_transfer_timing)}</.note>
        </.question>
        <.question
          :if={:insurance_unchanged in @asked}
          field={@form[:insurance_changed]}
          label={gettext("Did the insurance change during the work period?")}
          note={:insurance_status_change in @refused && refusal(:insurance_status_change)}
        />
      </div>

      <%= if Enum.any?(balances(), &(&1 in @asked)) do %>
        <hr class="border-grey-200" />
        <div>
          <h4 class="mb-3 role-subsection">
            {if @year,
              do: gettext("Since the start of %{year}, before this payout", year: @year),
              else: gettext("Since the start of the year, before this payout")}
          </h4>
          <div class="grid grid-cols-1 gap-4 @sm:grid-cols-2">
            <.money_field
              :if={:prior_taxable_income in @asked}
              field={@form[:prior_taxable_income]}
              label={gettext("Taxable income")}
            />
            <.money_field
              :if={:prior_social_base in @asked}
              field={@form[:prior_social_base]}
              label={gettext("Pension contribution base")}
              hint={gettext("Across all employers.")}
            />
            <.money_field
              :if={:prior_exempt_income in @asked}
              field={@form[:prior_exempt_income]}
              label={gettext("Tax-exempt income")}
            />
          </div>
        </div>
      <% end %>

      <div class="flex justify-end gap-2">
        <Button.button
          type="button"
          variant="outline"
          size="small"
          phx-click="cancel"
          phx-target={@target}
        >
          {gettext("Cancel")}
        </Button.button>
        <Button.button type="submit" variant="special" size="small">{gettext("Save")}</Button.button>
      </div>
    </.form>
    """
  end

  attr :field, FormField, required: true
  attr :label, :string, required: true
  attr :hint, :string, default: nil

  defp money_field(assigns) do
    ~H"""
    <div class="min-w-0">
      <label for={@field.id} class="mb-1.5 block role-label">{@label}</label>
      <div class="relative">
        <.input
          field={@field}
          type="text"
          inputmode="decimal"
          autocomplete="off"
          input_class="pr-10"
          aria-describedby={"#{@field.id}-currency"}
        />
        <span
          id={"#{@field.id}-currency"}
          class="pointer-events-none absolute top-0 right-3 flex h-8.5 items-center text-sm text-grey-600"
        >
          zł
        </span>
      </div>
      <p :if={@hint} class="mt-1.5 text-xs role-secondary">{@hint}</p>
    </div>
    """
  end

  attr :field, FormField, required: true
  attr :label, :string, required: true
  attr :note, :any, default: nil, doc: "why the given answer leaves no amount"
  slot :inner_block

  defp question(assigns) do
    ~H"""
    <div>
      <div class="flex min-h-8.5 items-center justify-between gap-4">
        <p id={"#{@field.id}-label"} class="min-w-0 flex-1 role-body text-grey-900">{@label}</p>
        <.choice field={@field} options={[{gettext("Yes"), "true"}, {gettext("No"), "false"}]} />
      </div>
      <.note :if={@note}>{@note}</.note>
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :field, FormField, required: true, doc: "named by the element `<id>-label`"
  attr :options, :list, required: true

  # Two plain radios side by side; neither is chosen until the person chooses.
  defp choice(assigns) do
    ~H"""
    <div
      role="radiogroup"
      aria-labelledby={"#{@field.id}-label"}
      class="flex h-8.5 shrink-0 items-center gap-4"
    >
      <label :for={{label, value} <- @options} class="flex h-full cursor-pointer items-center gap-2">
        <input
          type="radio"
          id={"#{@field.id}-#{value}"}
          name={@field.name}
          value={value}
          checked={to_string(@field.value) == value}
          class="size-4 rounded-sm border border-grey-700 text-grey-700 focus:ring-0 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring)"
        />
        <span class="text-sm text-grey-900">{label}</span>
      </label>
    </div>
    """
  end

  slot :inner_block, required: true

  # The Info page message as it lies on a white card (DESIGN.md "Page messages").
  defp note(assigns) do
    ~H"""
    <.alert class="mt-3 border-grey-700/10 bg-grey-100 [&>svg]:size-4">
      {render_slot(@inner_block)}
    </.alert>
    """
  end

  @impl true
  def handle_event("edit", _params, socket) do
    {:noreply, socket |> reset_form() |> assign(:editing, true) |> assign_view()}
  end

  def handle_event("cancel", _params, socket) do
    {:noreply, socket |> reset_form() |> assign(:editing, false) |> assign_view()}
  end

  def handle_event("change", %{"payout" => params}, socket) do
    {:noreply, socket |> put_params(params) |> assign(:dirty, true) |> assign_view()}
  end

  def handle_event("save", %{"payout" => params}, socket) do
    socket =
      socket |> put_params(params) |> assign(dirty: true, submitted?: true) |> assign_view()

    if socket.assigns.form.errors == [] do
      {:noreply, save(socket)}
    else
      {:noreply, socket}
    end
  end

  defp save(socket) do
    %{record: record, member: member, month: month, scope: scope, asked: asked} = socket.assigns
    {values, _errors} = parse(socket.assigns.params)

    # A person's save is the latest word, so the facts no longer come from a document.
    attributes =
      values
      |> Map.take(edited_fields(asked))
      |> Map.put(:source_blob_id, nil)

    result =
      if record,
        do: MemberPayrollInput.update(record, attributes, scope: scope),
        else:
          MemberPayrollInput.create(
            Map.merge(attributes, %{member_id: member.id, salary_month: month}),
            scope: scope
          )

    case result do
      {:ok, _record} ->
        socket
        |> assign(dirty: false, editing: false)
        |> reload()
        |> assign_view()

      {:error, _error} ->
        LiveToast.send_toast(:error, gettext("Could not save the payout details. Try again."))
        socket
    end
  end

  defp edited_fields(asked) do
    transfer_date = if :employer_ppk_income in asked, do: [:employer_ppk_date], else: []
    [:payout_date, :payout_date_basis, :gross] ++ asked ++ transfer_date
  end

  # A new month: the form opens by itself when there is nothing for the month yet.
  defp open(socket) do
    socket = socket |> assign(dirty: false, record: nil) |> load() |> reset_form()
    assign(socket, :editing, opens_itself?(socket))
  end

  # The records changed. A form nobody has typed in follows them.
  defp reload(socket) do
    %{record: record, contract: contract} = socket.assigns
    socket = load(socket)

    cond do
      socket.assigns.dirty ->
        socket

      is_nil(record) and not is_nil(socket.assigns.record) ->
        socket |> reset_form() |> assign(:editing, false)

      is_nil(contract) and not is_nil(socket.assigns.contract) ->
        socket = reset_form(socket)
        assign(socket, :editing, opens_itself?(socket))

      true ->
        reset_form(socket)
    end
  end

  defp opens_itself?(%{assigns: assigns}) do
    is_nil(assigns.record) and editable?(assigns.contract, assigns.member)
  end

  defp editable?(nil, _member), do: false
  defp editable?(%{contract_type: :b2b}, _member), do: false
  defp editable?(_contract, member), do: is_nil(member.archived_at)

  defp load(socket) do
    %{member: member, month: month, scope: scope} = socket.assigns
    facts = Calculation.load_facts([member.id], month, scope)
    record = Map.get(facts.inputs, member.id)

    assign(socket,
      facts: facts,
      record: record,
      contract: Calculation.basis(facts, member.id, record).contract,
      document_date: document_date(record, scope)
    )
  end

  defp document_date(%{source_blob_id: blob_id} = record, scope) when is_binary(blob_id) do
    case Ash.load!(record, :source_blob, scope: scope).source_blob do
      nil -> nil
      blob -> DateTime.to_date(blob.inserted_at)
    end
  end

  defp document_date(_record, _scope), do: nil

  defp reset_form(socket) do
    {params, balances_year} = saved_form(socket.assigns)
    assign(socket, params: params, balances_year: balances_year, submitted?: false)
  end

  # The form as the saved records fill it, and the year its balances are of.
  defp saved_form(%{facts: facts, member: member, record: record, month: month}) do
    basis = Calculation.basis(facts, member.id, record)
    year = basis.payout_date && basis.payout_date.year

    params =
      (record || %MemberPayrollInput{})
      |> answer_params()
      |> Map.merge(record |> current_balances(month, basis.payout_date) |> balance_params())
      |> Map.merge(%{
        "payout_date" => date_param(basis.payout_date),
        "payout_date_basis" => to_string(basis.payout_date_basis)
      })

    {params, year || stored_year(record, month)}
  end

  # Balances of another or an unknown year must not count, or be saved, as this year's.
  defp current_balances(nil, _month, _payout_date), do: nil
  defp current_balances(record, _month, nil), do: record

  defp current_balances(record, month, payout_date) do
    if stored_year(record, month) == payout_date.year,
      do: record,
      else: struct(record, Map.new(@balances, &{&1, nil}))
  end

  defp answer_params(record) do
    %{
      "gross" => amount_param(record.gross),
      "single_payment" => to_string(record.single_payment),
      "benefits" => to_string(negate(record.standard_pay)),
      "insurance_changed" => to_string(negate(record.insurance_unchanged)),
      "ppk" => ppk_param(record.employer_ppk_income),
      "employer_ppk_income" => ppk_amount_param(record.employer_ppk_income),
      "employer_ppk_date" => date_param(record.employer_ppk_date)
    }
  end

  # What was typed, with the balances blanked once the date moves to another year.
  defp put_params(socket, received) do
    %{params: previous, record: record, month: month, balances_year: balances_year} =
      socket.assigns

    params = Map.merge(previous, Map.take(received, Map.keys(previous)))

    case typed_year(params["payout_date"]) do
      year when is_nil(year) or year == balances_year ->
        assign(socket, :params, params)

      year ->
        balances =
          if year == stored_year(record, month),
            do: balance_params(record),
            else: balance_params(nil)

        assign(socket, params: Map.merge(params, balances), balances_year: year)
    end
  end

  # A year typed digit by digit passes through ones like 0002, which are no move.
  defp typed_year(value) do
    case parse_date(value) do
      %Date{year: year} when year >= 2000 -> year
      _ -> nil
    end
  end

  defp stored_year(nil, _month), do: nil
  defp stored_year(record, month), do: DropOtherYearBalances.year(record.payout_date, month)

  defp balance_params(record), do: Map.new(@balances, &{to_string(&1), amount_param(record && Map.get(record, &1))})

  # Everything shown, from the form's values while it is edited and from the records otherwise.
  defp assign_view(socket) do
    %{facts: facts, member: member, month: month, contract: contract} = socket.assigns

    %{editing?: editing?, type: type, asked: asked, input: input, date: date} =
      shown = shown(socket)

    outcome = evaluate(socket, input)
    refused = refused(type, outcome, input)
    derived = evaluate(socket, input && %{input | gross: nil})
    rows? = not editing? and not is_nil(contract) and type != :b2b

    assign(socket,
      editable?: shown.editable?,
      asked: asked,
      refused: refused,
      status: shown_status(socket, shown, refused, outcome),
      sentences: sentences(contract, refused, editing?),
      year: date && editing? && date.year,
      gross_hint: gross_hint(derived, Map.get(facts.hours, member.id, [])),
      rows: if(rows?, do: rows(input, outcome, asked, month), else: []),
      form: form(socket.assigns, shown.errors, asked)
    )
  end

  # What is on screen: the form's values while it is edited, the record's otherwise.
  defp shown(socket) do
    %{facts: facts, member: member, month: month, record: record, contract: contract} =
      socket.assigns

    editable? = editable?(contract, member)
    editing? = socket.assigns.editing and editable?
    {values, errors} = parse(socket.assigns.params)
    type = contract && contract.contract_type
    basis = Calculation.basis(facts, member.id, if(editing?, do: values, else: record))
    date = basis.payout_date || Date.end_of_month(month)
    asked = PayoutQuestions.asked(type, basis.declaration, member.birthday, date)

    %{
      editable?: editable?,
      editing?: editing?,
      errors: errors,
      type: type,
      date: basis.payout_date,
      declaration: basis.declaration,
      asked: asked,
      input:
        if(editing?,
          do: draft(record, values, asked, month),
          else: current_balances(record, month, basis.payout_date)
        )
    }
  end

  defp evaluate(%{assigns: %{facts: facts, member: member}}, input),
    do: Calculation.evaluate(facts, member.id, rate(facts, member), member.birthday, input)

  # The rate in force at the end of the month, if any.
  defp rate(facts, member), do: facts.rates |> Map.get(member.id, []) |> List.first()

  # An amount is only ever shown for what is saved.
  defp shown_status(%{assigns: assigns} = socket, shown, refused, outcome) do
    case status(assigns.contract, refused, missing(socket, shown, outcome), outcome) do
      {:ready, _amount} = ready ->
        if shown.editing? and assigns.params != elem(saved_form(assigns), 0),
          do: :unsaved,
          else: ready

      status ->
        status
    end
  end

  defp missing(%{assigns: %{facts: facts, member: member, contract: contract} = assigns}, shown, outcome) do
    birthday_needed? = PayoutQuestions.birthday_needed?(shown.type, shown.declaration)

    PayoutQuestions.missing(outcome, shown.asked, shown.input || %{}, %{
      active_contract?: not is_nil(contract) and contract.status == :active,
      birthday_missing?: is_nil(member.birthday) and birthday_needed?,
      bank_account?: present?(member.bank_account_number),
      rate?: not is_nil(rate(facts, member)),
      name?: present?(member.name),
      ppk_transfer?: shown.editing? and :employer_ppk_income in shown.asked and assigns.params["ppk"] == "true"
    })
  end

  defp sentences(nil, _refused, _editing?), do: []

  # While the form is open, a refusal its answers cause stands under the question instead.
  defp sentences(_contract, refused, editing?) do
    under_questions = if editing?, do: @answer_reasons, else: []
    (refused -- under_questions) |> Enum.map(&refusal/1) |> Enum.uniq()
  end

  defp form(%{params: params, submitted?: submitted?}, errors, asked) do
    shown = Enum.map(edited_fields(asked), &param_of/1)

    errors =
      if submitted?, do: Enum.filter(errors, fn {field, _error} -> field in shown end), else: []

    to_form(params, as: "payout", errors: errors)
  end

  defp param_of(:standard_pay), do: :benefits
  defp param_of(:insurance_unchanged), do: :insurance_changed
  defp param_of(field), do: field

  # The record as it would be saved.
  defp draft(record, values, asked, month) do
    record = record || %MemberPayrollInput{salary_month: month}

    same_year? =
      stored_year(record, month) == DropOtherYearBalances.year(values.payout_date, month)

    cleared = if same_year?, do: %{}, else: Map.new(@balances, &{&1, nil})

    struct(record, Map.merge(cleared, Map.take(values, edited_fields(asked))))
  end

  defp refused(:b2b, _outcome, _input), do: [:b2b_taxation]

  defp refused(_type, outcome, input) do
    # Typing the gross here settles a rate that changed during the month.
    if is_nil(input && input.gross),
      do: outcome.unsupported -- [:rate_change],
      else: outcome.unsupported
  end

  defp status(nil, _refused, _missing, _outcome), do: :no_contract
  defp status(_contract, [_ | _], _missing, _outcome), do: :review

  defp status(_contract, [], [], %{status: :calculated} = outcome), do: {:ready, outcome.result.amount}

  defp status(_contract, [], missing, _outcome), do: {:missing, max(length(missing), 1)}

  defp refusal(:multiple_payments),
    do: gettext("We can't calculate the amount yet when there are several payouts in a month.")

  defp refusal(:nonstandard_pay),
    do: gettext("We can't calculate the amount yet with benefits, sick pay or additional deductions.")

  defp refusal(:insurance_status_change),
    do: gettext("We can't calculate the amount yet when the insurance changed during the work period.")

  defp refusal(:ppk_transfer_timing),
    do: gettext("We only calculate a contribution transferred in the payout month, on or before the payout date.")

  defp refusal(reason), do: MonthlyPayout.unsupported_label(reason)

  defp gross_hint(derived, hours) do
    cond do
      :rate_change in derived.unsupported ->
        gettext("The rate changed during the month, so enter the gross amount.")

      is_nil(derived.gross) and hours != [] ->
        gettext("Enter the gross amount.")

      true ->
        gettext("If left empty, we will calculate it from the timesheet.")
    end
  end

  defp rows(input, outcome, asked, month) do
    answers = input || %MemberPayrollInput{salary_month: month}
    year = outcome.payout_date && outcome.payout_date.year

    [date_row(outcome), row(gettext("Gross amount"), outcome.gross)] ++
      Enum.flat_map(asked, fn
        :single_payment ->
          [row(gettext("Only payout in the month"), yes_no(answers.single_payment))]

        :standard_pay ->
          [row(gettext("Benefits and deductions"), benefits(answers.standard_pay))]

        :employer_ppk_income ->
          [ppk_row(answers)]

        :insurance_unchanged ->
          [row(gettext("Insurance change"), insurance(answers.insurance_unchanged))]

        balance ->
          [row(balance_label(balance, year), money(Map.get(answers, balance)))]
      end)
  end

  defp row(label, value), do: %{label: label, value: value, missing?: is_nil(value)}

  defp date_row(%{payout_date: date, payout_date_basis: basis}) do
    value =
      case {date, basis} do
        {nil, _} -> nil
        {date, :planned} -> gettext("%{date}, planned", date: TimeFormatter.format_date(date))
        {date, :actual} -> gettext("%{date}, actual", date: TimeFormatter.format_date(date))
        {date, nil} -> TimeFormatter.format_date(date)
      end

    %{label: gettext("Payout date"), value: value, missing?: is_nil(date) or is_nil(basis)}
  end

  defp ppk_row(%{employer_ppk_income: income, employer_ppk_date: date}) do
    label = gettext("Company PPK contribution")

    cond do
      is_nil(income) ->
        row(label, nil)

      Decimal.equal?(income, 0) ->
        row(label, pgettext("PPK contribution", "None"))

      is_nil(date) ->
        %{label: label, value: money(income), missing?: true}

      true ->
        row(label, "#{money(income)}, #{TimeFormatter.format_date(date)}")
    end
  end

  defp yes_no(nil), do: nil
  defp yes_no(true), do: gettext("Yes")
  defp yes_no(false), do: gettext("No")

  defp benefits(nil), do: nil
  defp benefits(true), do: pgettext("benefits", "None")
  defp benefits(false), do: pgettext("benefits", "Some")

  defp insurance(nil), do: nil
  defp insurance(true), do: pgettext("insurance change", "None")
  defp insurance(false), do: pgettext("insurance change", "There was one")

  defp balance_label(:prior_taxable_income, nil), do: gettext("Taxable income")
  defp balance_label(:prior_social_base, nil), do: gettext("Pension contribution base")
  defp balance_label(:prior_exempt_income, nil), do: gettext("Tax-exempt income")

  defp balance_label(:prior_taxable_income, year), do: gettext("Since the start of %{year}: taxable income", year: year)

  defp balance_label(:prior_social_base, year),
    do: gettext("Since the start of %{year}: pension contribution base", year: year)

  defp balance_label(:prior_exempt_income, year), do: gettext("Since the start of %{year}: tax-exempt income", year: year)

  defp money(nil), do: nil

  defp money(%Decimal{} = amount), do: Money.to_string!(Money.new!(:PLN, Decimal.round(amount, 2)))

  defp balances, do: @balances

  # The typed values as the record holds them, with what could not be read.
  defp parse(params) do
    {amounts, errors} =
      Enum.reduce([:gross | @balances], {%{}, []}, fn field, acc ->
        parse_into(acc, field, params[to_string(field)])
      end)

    date = parse_date(params["payout_date"])
    {ppk, ppk_errors} = parse_ppk(params)

    values =
      Map.merge(amounts, %{
        payout_date: date,
        payout_date_basis: date && parse_basis(params["payout_date_basis"]),
        single_payment: parse_boolean(params["single_payment"]),
        standard_pay: negate(parse_boolean(params["benefits"])),
        insurance_unchanged: negate(parse_boolean(params["insurance_changed"]))
      })

    {Map.merge(values, ppk), errors ++ ppk_errors}
  end

  defp parse_into({values, errors}, field, text) do
    case parse_amount(text) do
      {:ok, amount} -> {Map.put(values, field, amount), errors}
      {:error, error} -> {Map.put(values, field, nil), [{field, error} | errors]}
    end
  end

  # "No" is a transfer of nothing; "Yes" needs the amount.
  defp parse_ppk(%{"ppk" => "false"}), do: {%{employer_ppk_income: Decimal.new(0), employer_ppk_date: nil}, []}

  defp parse_ppk(%{"ppk" => "true"} = params) do
    date = parse_date(params["employer_ppk_date"])

    {amount, errors} =
      case parse_amount(params["employer_ppk_income"]) do
        {:ok, amount} ->
          if is_nil(amount) or Decimal.equal?(amount, 0),
            do: {nil, [employer_ppk_income: {gettext("Enter the contribution amount"), []}]},
            else: {amount, []}

        {:error, error} ->
          {nil, [employer_ppk_income: error]}
      end

    {%{employer_ppk_income: amount, employer_ppk_date: date}, errors}
  end

  defp parse_ppk(_params), do: {%{employer_ppk_income: nil, employer_ppk_date: nil}, []}

  defp parse_amount(text) do
    text = String.replace(text || "", ~r/[\s\x{00A0}\x{202F}]/u, "")

    cond do
      text == "" ->
        {:ok, nil}

      Regex.match?(~r/^\d{1,12}([.,]\d{1,2})?$/, text) ->
        {:ok, Decimal.new(String.replace(text, ",", "."))}

      String.starts_with?(text, "-") ->
        {:error, {"must be greater than or equal to %{number}", number: 0}}

      true ->
        {:error, {"is invalid", []}}
    end
  end

  defp parse_date(value) do
    case Date.from_iso8601(value || "") do
      {:ok, date} -> date
      {:error, _} -> nil
    end
  end

  defp parse_basis("planned"), do: :planned
  defp parse_basis("actual"), do: :actual
  defp parse_basis(_), do: nil

  defp parse_boolean("true"), do: true
  defp parse_boolean("false"), do: false
  defp parse_boolean(_), do: nil

  defp negate(nil), do: nil
  defp negate(value), do: not value

  defp date_param(nil), do: ""
  defp date_param(date), do: Date.to_iso8601(date)

  defp amount_param(nil), do: ""

  defp amount_param(amount), do: amount |> Decimal.round(2) |> Firmowid.Cldr.Number.to_string!(format: "0.00")

  defp ppk_param(nil), do: ""
  defp ppk_param(amount), do: to_string(not Decimal.equal?(amount, 0))

  defp ppk_amount_param(nil), do: ""

  defp ppk_amount_param(amount), do: if(Decimal.equal?(amount, 0), do: "", else: amount_param(amount))

  defp present?(value), do: value not in [nil, ""]
end
