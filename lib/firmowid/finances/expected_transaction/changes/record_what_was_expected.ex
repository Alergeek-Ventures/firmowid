defmodule Firmowid.Finances.ExpectedTransaction.Changes.RecordWhatWasExpected do
  @moduledoc """
  Adds to the event of an unlinked transaction what the expectation stood for: its forecast key or
  its invoices. The forecast, or an invoice issued again, may replace the expectation with a new
  row, and `Firmowid.Invoicing.Matching.Refusals` recognizes it by these. A person's own
  expectation has neither.
  """
  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, context) do
    # Before the write, not while building: a permission check builds the changeset of an empty record.
    Changeset.before_action(changeset, fn changeset ->
      expected =
        Ash.load!(changeset.data, [:forecast_key, :sales_invoices], Ash.Context.to_opts(context))

      Changeset.set_context(changeset, %{
        ash_events_metadata: %{
          forecast_key: expected.forecast_key,
          sales_invoice_ids: Enum.map(expected.sales_invoices, & &1.id)
        }
      })
    end)
  end
end
