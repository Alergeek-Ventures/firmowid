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

  @doc "Renders the warning: both accounts side by side (stacked when narrow), and what to do before paying."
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
      title={gettext("Different account number than before")}
    >
      <%!-- On a phone the text starts under the icon, so a Polish number keeps to one line at 360px. --%>
      <div class="mt-1 flex flex-col gap-3 max-sm:-ml-8">
        <p :if={@change.unpaid_since}>
          {gettext(
            "This account number first appeared for this seller on the invoice from %{date}, which has not been paid yet.",
            date: TimeFormatter.format_date(@change.unpaid_since)
          )}
        </p>
        <dl class="flex flex-wrap gap-x-6 gap-y-3">
          <div :for={row <- @rows} class="sm:min-w-61">
            <dt>{row.label}</dt>
            <dd class="font-mono text-xs font-semibold">{row.account}</dd>
          </div>
        </dl>
        <p>
          <%= if @read_from_document? do %>
            {gettext("Compare the number with the invoice, because we may have misread it.")}
          <% end %>
          {gettext(
            "Before you pay, contact the seller and ask about the change of the account number. Use a phone number or e-mail address you already know."
          )}
        </p>
      </div>
    </.alert>
    """
  end

  @doc "The short form beside an invoice's status, for where the warning itself is not on screen yet."
  @spec badge_label() :: String.t()
  def badge_label, do: gettext("Different account")

  @spec rows(SellerAccount.change()) :: [%{label: String.t(), account: String.t()}]
  defp rows(change) do
    [
      %{label: gettext("On this invoice"), account: grouped(change.account)},
      %{
        label: gettext("Previously (%{date})", date: TimeFormatter.format_date(change.previous_on)),
        account: grouped(change.previous_account)
      }
    ]
  end

  defp grouped(account), do: account |> AccountNumber.groups() |> Enum.join(" ")
end
