defmodule FirmowidWeb.Invoicing.Components.SellerAccountWarning do
  @moduledoc """
  The warning that a cost invoice asks to pay to another account than the seller's earlier ones
  (`Firmowid.Invoicing.SellerAccount`). It stands before every button that copies the account.
  """
  use FirmowidWeb, :html

  import FirmowidWeb.DesignSystem.Components.Alert

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Invoicing.SellerAccount
  alias Firmowid.TimeFormatter

  @doc "Renders the warning: both accounts one under the other, and what to do before paying."
  @spec seller_account_warning(map()) :: Phoenix.LiveView.Rendered.t()
  attr :id, :string, required: true
  attr :change, :map, required: true, doc: "a `SellerAccount.change/0`"

  attr :read_from_document?, :boolean,
    required: true,
    doc: "the number was read from a document, so it may be misread"

  def seller_account_warning(assigns) do
    assigns = assign(assigns, :rows, rows(assigns.change))

    ~H"""
    <.alert
      id={@id}
      tone="danger"
      title={gettext("Different account number than on earlier invoices")}
    >
      <%!-- On a phone the text starts under the icon, so a Polish number keeps to one line at 360px. --%>
      <div class="flex flex-col gap-3 max-sm:-ml-8">
        <p :if={@change.unpaid_since}>
          {gettext(
            "This account number first appeared for this seller on the invoice from %{date}, which has not been paid yet.",
            date: TimeFormatter.format_date(@change.unpaid_since)
          )}
        </p>
        <dl class="flex flex-col gap-2">
          <div :for={row <- @rows}>
            <dt>{row.label}</dt>
            <dd class="flex flex-wrap gap-x-[1ch] font-mono text-xs">
              <span
                :for={{group, differs?} <- row.groups}
                class={[differs? && "font-semibold"]}
                phx-no-format
              >{group}</span>
            </dd>
          </div>
        </dl>
        <p>
          <%= if @read_from_document? do %>
            {gettext(
              "We read the number from the document, so compare it with the invoice first: it may have been misread."
            )}
          <% end %>
          {gettext(
            "Before you pay, call the seller on a number you know from working with them before and ask whether they have changed their account. Do not use the phone number or e-mail address from this invoice or from the message it came in."
          )}
        </p>
      </div>
    </.alert>
    """
  end

  @doc "The short form beside an invoice's status, for where the warning itself is not on screen yet."
  @spec badge_label() :: String.t()
  def badge_label, do: gettext("Different account")

  @spec rows(SellerAccount.change()) :: [%{label: String.t(), groups: [{String.t(), boolean()}]}]
  defp rows(change) do
    account = AccountNumber.groups(change.account)
    previous = AccountNumber.groups(change.previous_account)

    [
      %{label: gettext("On this invoice"), groups: marked(account, previous)},
      %{
        label:
          gettext("Previously (invoice from %{date})",
            date: TimeFormatter.format_date(change.previous_on)
          ),
        groups: marked(previous, account)
      }
    ]
  end

  # The groups with whether they differ from those in the same place of the other number.
  defp marked(groups, others) do
    for {group, index} <- Enum.with_index(groups), do: {group, group != Enum.at(others, index)}
  end
end
