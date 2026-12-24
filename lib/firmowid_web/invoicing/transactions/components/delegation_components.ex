defmodule FirmowidWeb.Invoicing.Transactions.Components.DelegationComponents do
  @moduledoc "Business trip proposals and the matched business trip of a bank transaction."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Delegations.Settlement
  alias Firmowid.Finances.Transaction
  alias FirmowidWeb.Delegations.Utilities.DelegationPresentation
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Management.Utilities.Navigation
  alias Phoenix.LiveView.Rendered

  attr :suggestions, :list, required: true
  attr :accent, :string, values: ~w(rust teal), required: true
  slot :inner_block, doc: "what follows the proposals, such as the other options"

  @doc "Renders the unpaid advances and settlements the transaction may pay, each with a confirmation."
  @spec proposals(map()) :: Rendered.t()
  def proposals(assigns) do
    ~H"""
    <InvoicePage.panel
      id="delegation-suggestions"
      data-state="delegation-open"
      align="start"
      title={gettext("Match business trip")}
      class="max-lg:order-1 max-md:px-4"
    >
      <InvoicePage.panel_text>
        {pgettext("transaction page", "Business trips this transaction may settle")}
      </InvoicePage.panel_text>
      <div class="flex flex-col gap-2">
        <InvoicePage.proposal_card
          :for={{suggestion, index} <- Enum.with_index(@suggestions)}
          id={"delegation-suggestion-#{suggestion.delegation_id}-#{suggestion.payment}"}
          accent={@accent}
          name={"#{payment_label(suggestion.payment)} · #{suggestion.title}"}
          meta={
            "#{suggestion.name} · #{DelegationPresentation.format_range(suggestion.start_date, suggestion.end_date)}"
          }
          amount={suggestion.expected_amount}
          score_id={"delegation-amount-match-#{suggestion.delegation_id}-#{suggestion.payment}"}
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
              phx-click="connect_delegation"
              phx-value-delegation_id={suggestion.delegation_id}
              phx-value-payment={suggestion.payment}
              variant={if index == 0, do: "primary", else: "outline"}
              accent={@accent}
              size="small"
            >
              {gettext("Match")}
            </.button>
          </:action>
        </InvoicePage.proposal_card>
      </div>
      {render_slot(@inner_block)}
    </InvoicePage.panel>
    """
  end

  attr :transaction, Transaction, required: true
  attr :admin?, :boolean, required: true

  @doc "Renders the business trip the transaction settles; its details and unlinking are for administrators."
  @spec matched(map()) :: Rendered.t()
  def matched(assigns) do
    assigns = assign(assigns, :delegation, if(assigns.admin?, do: assigns.transaction.delegation))

    ~H"""
    <InvoicePage.panel
      id="delegation-confirmation"
      data-state="delegation"
      align="start"
      title={gettext("Business trip")}
      class="max-lg:order-1 max-md:px-4"
    >
      <:action>
        <InvoicePage.complete_status
          :if={@admin?}
          undo
          id="disconnect-delegation"
          phx-click="disconnect_delegation"
          title={gettext("Unlink business trip")}
          aria-label={gettext("Unlink business trip")}
        />
        <InvoicePage.complete_status :if={!@admin?} />
      </:action>
      <InvoicePage.panel_text>
        {if @admin?,
          do:
            gettext(
              "This transaction was linked to the business trip below. Not the right one? Unlink it."
            ),
          else: gettext("This transaction was linked to a business trip.")}
      </InvoicePage.panel_text>
      <div class="flex flex-col">
        <InvoicePage.detail_row
          label={pgettext("business trip transfer", "Pays for")}
          value={payment_label(@transaction.delegation_payment)}
          compact
          closed
          stacked
        />
        <InvoicePage.detail_row
          label={pgettext("transaction page", "Transferred amount")}
          value={Money.abs(@transaction.signed_amount)}
          compact
          closed
          stacked
        />
        <%= if @delegation do %>
          <InvoicePage.detail_row
            :if={expected = expected_payment(@delegation, @transaction)}
            label={pgettext("business trip transfer", "Amount from the business trip")}
            value={expected.amount}
            compact
            closed
            stacked
          />
          <InvoicePage.detail_row
            label={gettext("Employee")}
            value={@delegation.member.display_name}
            compact
            closed
            stacked
          />
          <InvoicePage.detail_row
            label={gettext("Business trip")}
            value={@delegation.title}
            note={DelegationPresentation.format_range(@delegation.start_date, @delegation.end_date)}
            compact
            closed
            stacked
          />
        <% end %>
      </div>
      <%!-- A cancelled trip has no page of its own. --%>
      <div :if={@delegation && @delegation.status != :cancelled} class="flex justify-end">
        <.link
          kind="button"
          variant="outline"
          size="small"
          navigate={Navigation.employee_delegation_path(@delegation.member_id, @delegation.reference)}
        >
          {pgettext("transaction page", "View business trip")}
        </.link>
      </div>
    </InvoicePage.panel>
    """
  end

  defp expected_payment(delegation, transaction) do
    Enum.find(Settlement.payments(delegation), &(&1.kind == transaction.delegation_payment))
  end

  defp payment_label(:advance), do: gettext("Advance")
  defp payment_label(:settlement), do: pgettext("business trip transfer", "Settlement")
end
