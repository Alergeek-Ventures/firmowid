defmodule Firmowid.Invoicing.ExpectedInvoice.Changes.FollowCycle do
  @moduledoc "Takes the data of an occurrence from its cycle, dropping what a person changed in it."
  use Ash.Resource.Change

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.Invoicing.Services.ExpectedToInvoice

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      id = Ash.Changeset.get_attribute(changeset, :recurring_invoice_id)

      case Invoicing.get_recurring_invoice(id, Ash.Context.to_opts(context)) do
        {:ok, cycle} -> follow(changeset, cycle)
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp follow(changeset, cycle) do
    date = Schedule.date(cycle, Ash.Changeset.get_attribute(changeset, :period))

    attributes =
      cycle
      |> ExpectedToInvoice.fields()
      |> Map.delete(:ksef_invoice_kind)
      |> Map.merge(%{
        issue_date: date,
        payment_days: cycle.payment_days,
        amount: cycle.amount,
        items:
          for(
            item <- ExpectedToInvoice.items(cycle),
            do: %{item | name: MonthInName.fill(item.name, date)}
          ),
        edited_at: nil
      })

    Ash.Changeset.force_change_attributes(changeset, attributes)
  end
end
