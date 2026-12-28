defmodule FirmowidWeb.Inbox.Utilities.Queue.RegularInvoices do
  @moduledoc """
  Clients who get the same invoice every month, with a cycle proposed for each
  (`Firmowid.Invoicing.RecurringInvoice.Detection`). Only on a plan that has recurring invoices.
  """
  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Inbox.Utilities.Queue.Format, only: [money: 1, short_legal_forms: 1]

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing.RecurringInvoice.Detection
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Components.Recurrence

  @doc "One item per client, there until a cycle begins or someone says it is not a regular invoice."
  @spec items(Ash.Scope.t(), Organization.t(), Date.t()) :: [Item.t()]
  def items(scope, organization, today) do
    if PlanCatalog.includes?(organization.billing_plan, :expected_invoices),
      do: scope |> Detection.suggestions(today) |> Enum.map(&item(&1, today)),
      else: []
  end

  defp item(%{last: last, planned: [next | _] = planned} = suggestion, today) do
    amount = money(last.effective_amount_due)
    record_id = "#{last.id}:#{suggestion.issue_day}"

    %{
      id: "regular-invoice-#{client_key(suggestion.nip)}",
      section: Item.section_by_due(next, today),
      category: :sales,
      side: :sales,
      icon: "repeat",
      title: gettext("Looks like a regular invoice"),
      amount: amount,
      income?: true,
      context: nil,
      person: short_legal_forms(last.effective_buyer_display_name_label),
      series: %{
        issued:
          for(
            invoice <- suggestion.invoices,
            do: %{
              date: Recurrence.short_date(invoice.issue_date),
              number: invoice.invoice_number,
              amount: amount
            }
          ),
        planned: for(date <- planned, do: %{date: Recurrence.short_date(date), amount: amount})
      },
      note:
        gettext(
          "Each forecast waits in the inbox on its day, and nothing goes to KSeF until you issue it. You can change or end the cycle at any time."
        ),
      not_this: gettext("Not a regular invoice"),
      decisions: [
        %{
          action: :add_recurring_invoice,
          record_id: record_id,
          label: pgettext("recurring invoice", "Add"),
          primary?: true
        },
        %{
          action: :add_and_change_recurring_invoice,
          record_id: record_id,
          label: gettext("Add and change"),
          primary?: false
        }
      ]
    }
  end

  # The client's, so the answer that it is not a regular invoice holds for the next months too. Every
  # member may read the ids of items put aside, so the NIP itself is not in it.
  defp client_key(nip), do: :sha256 |> :crypto.hash(nip) |> Base.encode16(case: :lower) |> binary_part(0, 16)
end
