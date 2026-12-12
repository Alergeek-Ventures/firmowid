defmodule Firmowid.Invoicing.Changes.SkipHistory do
  @moduledoc """
  Skips an invoice imported from KSeF more than two months after its issue date. Such an
  invoice comes from the company's history, settled before it reached Firmowid, so it is
  neither matched to a payment, nor listed as overdue, nor expected in the bank. It can be
  restored for matching like any skipped invoice.
  """
  use Ash.Resource.Change

  alias Firmowid.LocalDate

  @history_months 2

  @doc "Skips the invoice when its issue date is more than two months before today."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    history_end = Date.shift(LocalDate.today(), month: -@history_months)

    case Ash.Changeset.get_attribute(changeset, :issue_date) do
      %Date{} = issue_date ->
        if Date.before?(issue_date, history_end),
          do: Ash.Changeset.force_change_attribute(changeset, :skip_invoicing, true),
          else: changeset

      nil ->
        changeset
    end
  end
end
