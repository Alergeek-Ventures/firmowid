defmodule FirmowidWeb.Delegations.Components.Settlement.ForeignCurrency do
  @moduledoc "Function components for foreign-currency delegation expense settlement."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidWeb.Delegations.Components.Settlement.Documents, only: [document_pill: 1]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Delegations.Utilities.DelegationPresentation
  alias FirmowidWeb.Delegations.Utilities.SettlementPresentation
  alias Phoenix.HTML.Form
  alias Phoenix.LiveView.Rendered

  @company_currency "PLN"

  @doc "Renders document number, amount, currency, and foreign-currency settlement fields."
  @spec document_fields(map()) :: Rendered.t()
  attr :expense, :any, required: true
  attr :form, Form, required: true
  attr :currency, :string, default: nil
  attr :foreign_currency_mode, :atom, default: :notice
  attr :nbp_settlement, :map, default: nil
  attr :statement_upload, :any, required: true
  attr :statement_blob, :any, default: nil
  attr :statement_expense_id, :string, default: nil

  def document_fields(assigns) do
    amount_field = assigns.form[:expense_amount]
    currency = assigns.currency || expense_currency(amount_field.value)

    assigns =
      assigns
      |> assign(:amount_field, amount_field)
      |> assign(:currency, currency)
      |> assign(:foreign_currency?, currency != @company_currency)

    ~H"""
    <.input id={"document-number-#{@expense.id}"} field={@form[:document_number]} type="text">
      <:label_slot>
        <span class="inline-flex items-center gap-1">
          <Lucideicons.sparkles class="size-4" aria-hidden="true" /> {gettext("Document no.")}
        </span>
      </:label_slot>
    </.input>
    <div class="flex items-end gap-2">
      <div class="w-25 shrink-0">
        <.input
          id={"expense-amount-#{@expense.id}"}
          field={@form[:expense_amount]}
          value={amount_value(@form[:expense_amount].value)}
          type="number"
          min="0"
          step="0.01"
          input_class="w-25"
        >
          <:label_slot>
            <span class="inline-flex items-center gap-1">
              <Lucideicons.sparkles class="size-4" aria-hidden="true" /> {gettext("Amount")}
            </span>
          </:label_slot>
        </.input>
      </div>
      <.input
        id={"expense-currency-#{@expense.id}"}
        name={"expense_currencies[#{@expense.id}]"}
        value={@currency}
        type="select"
        options={currency_options()}
        input_class={["w-24 shrink-0", @foreign_currency? && "bg-teal-100"]}
        aria-label={gettext("Currency")}
      />
    </div>
    <.foreign_currency_settlement
      :if={@foreign_currency?}
      expense={@expense}
      form={@form}
      currency={@currency}
      mode={@foreign_currency_mode}
      nbp_settlement={@nbp_settlement}
      statement_upload={@statement_upload}
      statement_blob={@statement_blob}
      statement_expense_id={@statement_expense_id}
    />
    """
  end

  attr :expense, :any, required: true
  attr :form, Form, required: true
  attr :currency, :string, required: true
  attr :mode, :atom, required: true
  attr :nbp_settlement, :map, default: nil
  attr :statement_upload, :any, required: true
  attr :statement_blob, :any, default: nil
  attr :statement_expense_id, :string, default: nil

  defp foreign_currency_settlement(%{mode: :notice} = assigns) do
    ~H"""
    <section
      id={"foreign-currency-notice-#{@expense.id}"}
      class="mt-1 flex w-full flex-wrap items-center justify-between gap-3 rounded-lg border border-grey-200 bg-teal-100 p-6 text-teal-700 sm:col-span-2 lg:col-span-3"
    >
      <p>{gettext("Foreign currency detected")}</p>
      <div class="flex gap-2">
        <.button
          type="button"
          variant="primary"
          accent="teal"
          size="small"
          phx-click="foreign-currency-action"
          phx-value-action="statement"
          phx-value-expense-id={@expense.id}
        >{gettext("I have the amount from the statement")}</.button>
        <.button
          type="button"
          variant="primary"
          accent="teal"
          size="small"
          phx-click="foreign-currency-action"
          phx-value-action="nbp"
          phx-value-expense-id={@expense.id}
        >{gettext("Convert at the NBP rate")}</.button>
      </div>
    </section>
    """
  end

  defp foreign_currency_settlement(assigns) do
    statement_entry =
      if assigns.statement_expense_id == assigns.expense.id do
        List.first(assigns.statement_upload.entries)
      end

    assigns =
      assigns
      |> assign(:mode_label, mode_label(assigns.mode))
      |> assign(:statement_entry, statement_entry)

    ~H"""
    <section class="mt-1 grid w-full grid-cols-subgrid gap-3 sm:col-span-2 lg:col-span-3">
      <div class="flex items-start">
        <.button
          type="button"
          variant="unstyled"
          class="inline-flex cursor-pointer items-center gap-1 text-sm/6 font-medium text-teal-700"
          phx-click="foreign-currency-action"
          phx-value-action="notice"
          phx-value-expense-id={@expense.id}
        ><Lucideicons.chevron_left class="size-4" />{@mode_label}</.button>
      </div>
      <%= if @mode == :statement do %>
        <div>
          <.label for={@statement_upload.ref} class="mb-2">{gettext("Account statement")}</.label>
          <.statement_document :if={@statement_blob} expense_id={@expense.id} blob={@statement_blob} />
          <.document_pill
            :if={!@statement_blob && @statement_entry}
            filename={@statement_entry.client_name}
            loading?
          />
          <%!-- TODO(design-review): provisional (DSL migration): border-grey-200 bg-grey-200 removed, looks
            as before (with them, a lighter 1px ring on hover). Alternative: restore them. --%>
          <.button
            :if={!@statement_blob && !@statement_entry}
            as="label"
            for={@statement_upload.ref}
            type="button"
            variant="tertiary"
            size="small"
            phx-click="select-statement-expense"
            phx-value-id={@expense.id}
          >{gettext("Upload a document")}</.button>
        </div>
        <.settlement_amount_field form={@form} expense_id={@expense.id} currency="PLN" />
      <% else %>
        <div>
          <.label class="mb-2">
            {gettext("Rate | %{date}",
              date: SettlementPresentation.format_date(@nbp_settlement && @nbp_settlement.date)
            )}
          </.label>
          <div class="rounded-lg border border-grey-200 bg-transparent px-3 py-1.5 text-base/tight text-grey-700">
            {format_rate(@currency, @nbp_settlement, "PLN")}
          </div>
        </div>
        <.nbp_amount_field
          expense_id={@expense.id}
          amount={@nbp_settlement && @nbp_settlement.amount}
          currency="PLN"
        />
      <% end %>
    </section>
    """
  end

  attr :expense_id, :string, required: true
  attr :blob, :any, required: true

  defp statement_document(assigns) do
    ~H"""
    <.document_pill filename={@blob.original_filename} url={@blob.url}>
      <:action>
        <.button
          type="button"
          variant="unstyled"
          class="cursor-pointer text-grey-500"
          phx-click="remove-statement-document"
          phx-value-expense-id={@expense_id}
          aria-label={gettext("Remove %{name}", name: @blob.original_filename)}
        ><Lucideicons.x class="size-3" /></.button>
      </:action>
    </.document_pill>
    """
  end

  attr :form, Form, required: true
  attr :expense_id, :string, required: true
  attr :currency, :string, required: true

  defp settlement_amount_field(assigns) do
    ~H"""
    <div class="flex items-end gap-2">
      <div class="w-25 shrink-0">
        <.input
          id={"settlement-amount-#{@expense_id}"}
          field={@form[:settlement_amount]}
          value={amount_value(@form[:settlement_amount].value)}
          type="number"
          label={gettext("Amount in %{currency}", currency: @currency)}
          min="0"
          step="0.01"
          placeholder="0,00"
          input_class="w-25"
        />
      </div><span
        id={"settlement-currency-#{@expense_id}"}
        class="shrink-0 pb-2 text-sm whitespace-nowrap text-grey-500"
      >{@currency}</span>
    </div>
    """
  end

  attr :expense_id, :string, required: true
  attr :amount, :any, default: nil
  attr :currency, :string, required: true

  defp nbp_amount_field(assigns) do
    ~H"""
    <div class="flex items-end gap-2">
      <div class="w-25 shrink-0">
        <.label class="mb-2">{gettext("After conversion")}</.label><div
          id={"settlement-amount-#{@expense_id}"}
          class="rounded-lg border border-grey-200 bg-transparent px-3 py-1.5 text-base/tight text-grey-700"
        >
          {Money.to_string!(@amount, fractional_digits: 2, currency_symbol: "")}
        </div>
      </div><span
        id={"settlement-currency-#{@expense_id}"}
        class="shrink-0 pb-2 text-sm whitespace-nowrap text-grey-500"
      >{@currency}</span>
    </div>
    """
  end

  defp currency_options do
    popular = ~w(PLN EUR GBP USD)
    currencies = Enum.map(Money.known_current_currencies(), &Atom.to_string/1)
    [{gettext("Most used"), popular}, {gettext("All currencies"), currencies -- popular}]
  end

  defp mode_label(:statement), do: gettext("I have the amount from the statement")
  defp mode_label(:nbp), do: gettext("Convert at the NBP rate")
  defp format_rate(_source, nil, _target), do: gettext("Could not fetch the rate")

  defp format_rate(source, %{rate: rate}, target),
    do: "1 #{source} = #{DelegationPresentation.format_rate(rate)} #{target}"

  defp expense_currency(%Money{} = amount), do: amount |> Money.to_currency_code() |> Atom.to_string()

  defp expense_currency(%{"currency" => currency}) when is_binary(currency), do: currency
  defp expense_currency(_amount), do: @company_currency

  # A number input drops a localized Money string such as "16,50 zł", so render the plain decimal.
  defp amount_value(%Money{} = amount), do: Money.to_decimal(amount)
  defp amount_value(amount), do: amount
end
