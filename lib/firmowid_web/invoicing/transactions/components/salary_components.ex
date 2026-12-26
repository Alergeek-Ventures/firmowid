defmodule FirmowidWeb.Invoicing.Transactions.Components.SalaryComponents do
  @moduledoc "Salary proposals and the matched salary of a bank transaction."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.Transaction
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Management.Utilities.Navigation
  alias FirmowidWeb.Payroll.Components.PayoutEstimates
  alias Phoenix.LiveView.Rendered

  attr :suggestions, :list, required: true
  slot :inner_block, doc: "what follows the proposals, such as the other options"

  @doc "Renders salary candidates with an explicit manual confirmation action."
  @spec proposals(map()) :: Rendered.t()
  def proposals(assigns) do
    ~H"""
    <InvoicePage.panel
      id="salary-suggestions"
      data-state="salary-open"
      align="start"
      title={gettext("Match salary")}
      class="max-lg:order-1 max-md:px-4"
    >
      <InvoicePage.panel_text>
        {pgettext("transaction page", "Potential salaries for this transaction")}
      </InvoicePage.panel_text>
      <div class="flex flex-col gap-2">
        <InvoicePage.proposal_card
          :for={{suggestion, index} <- Enum.with_index(@suggestions)}
          id={"salary-suggestion-#{suggestion.member_id}-#{suggestion.month}"}
          accent="rust"
          name={"#{suggestion.name} · #{month_label(suggestion.month)}"}
          meta={
            suggestion.payout_variant &&
              gettext("Example: %{variant}",
                variant: PayoutEstimates.variant_label(suggestion.payout_variant)
              )
          }
          amount={suggestion.expected_amount}
          score_id={"salary-amount-match-#{suggestion.member_id}-#{suggestion.month}"}
          level={if Money.zero?(suggestion.difference), do: :high, else: :mid}
          score_text={
            gettext("Difference from transfer: %{amount}", amount: to_string(suggestion.difference))
          }
          score_text_class={[
            if(Money.zero?(suggestion.difference), do: "text-moss-700", else: "text-rust-700")
          ]}
          stack
        >
          <:action>
            <.button
              type="button"
              phx-click="connect_salary"
              phx-value-member_id={suggestion.member_id}
              phx-value-month={Date.to_iso8601(suggestion.month)}
              variant={if index == 0, do: "primary", else: "outline"}
              accent="rust"
              size="small"
            >
              {pgettext("match salary", "Confirm")}
            </.button>
          </:action>
        </InvoicePage.proposal_card>
      </div>
      {render_slot(@inner_block)}
    </InvoicePage.panel>
    """
  end

  attr :transaction, Transaction, required: true
  attr :gross_amount, Money, default: nil
  attr :expected_amount, Money, default: nil
  attr :payout_variant, :atom, default: nil
  attr :admin?, :boolean, required: true

  @doc "Renders the salary assignment, with expected pay and payroll controls restricted to administrators."
  @spec matched(map()) :: Rendered.t()
  def matched(assigns) do
    ~H"""
    <InvoicePage.panel
      id="salary-confirmation"
      data-state="salary"
      align="start"
      title={gettext("Salary")}
      class="max-lg:order-1 max-md:px-4"
    >
      <:action>
        <InvoicePage.complete_status
          :if={@admin?}
          undo
          id="disconnect-salary"
          phx-click="disconnect_salary"
          title={gettext("Unlink salary")}
          aria-label={gettext("Unlink salary")}
        />
        <InvoicePage.complete_status :if={!@admin?} />
      </:action>
      <InvoicePage.panel_text>
        {matched_text(@admin?, @transaction.salary_linked_automatically?)}
      </InvoicePage.panel_text>
      <div class="flex flex-col">
        <InvoicePage.detail_row
          label={pgettext("transaction page", "Transferred amount")}
          value={Money.abs(@transaction.signed_amount)}
          compact
          closed
          stacked
        />
        <InvoicePage.detail_row
          :if={not is_nil(@transaction.salary_member)}
          label={gettext("Employee")}
          value={@transaction.salary_member.display_name}
          compact
          closed
          stacked
        />
        <InvoicePage.detail_row
          label={gettext("Salary month")}
          value={month_label(@transaction.salary_month)}
          compact
          closed
          stacked
        />
        <InvoicePage.detail_row
          :if={@admin?}
          label={gettext("Gross")}
          value={@gross_amount || gettext("Unavailable")}
          compact
          closed
          stacked
        />
        <%!-- A B2B estimate equals the gross amount, so a second row would only repeat it. --%>
        <InvoicePage.detail_row
          :if={(@admin? and @expected_amount) && @payout_variant not in [nil, :b2b]}
          label={pgettext("transaction page", "Estimated take-home pay")}
          value={"≈ #{@expected_amount}"}
          note={PayoutEstimates.variant_label(@payout_variant)}
          extra_note={estimate_note()}
          compact
          closed
          stacked
        />
      </div>
      <div :if={@admin? and @transaction.salary_member_id} class="flex justify-end">
        <.link
          kind="button"
          variant="outline"
          size="small"
          navigate={
            Navigation.employee_path(@transaction.salary_member_id, %{
              miesiac: @transaction.salary_month
            })
          }
        >
          {pgettext("transaction page", "View timesheet")}
        </.link>
      </div>
    </InvoicePage.panel>
    """
  end

  defp matched_text(true, true),
    do: gettext("Firmowid linked this transfer to the salary below by itself. Not the right one? Unlink it.")

  defp matched_text(true, _by_a_person_or_unknown),
    do: gettext("This transfer was linked to the salary below. Not the right one? Unlink it.")

  defp matched_text(false, _linked), do: gettext("This transfer was linked to a salary.")

  defp estimate_note, do: gettext("Estimate only — excludes employee declarations and earlier payments this year.")

  defp month_label(month) do
    month
    |> Firmowid.Cldr.Date.to_string!(format: "LLLL y")
    |> String.capitalize()
  end
end
