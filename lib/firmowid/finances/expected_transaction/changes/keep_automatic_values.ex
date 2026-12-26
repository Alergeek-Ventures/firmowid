defmodule Firmowid.Finances.ExpectedTransaction.Changes.KeepAutomaticValues do
  @moduledoc """
  Marks an expectation kept by an automation as edited by a person and remembers the date and
  amount the automation had set, so it leaves the expectation alone and the edit can be taken back.
  The same amount given again counts as an edit too: the person confirmed it, so it must not change
  any more. A further edit keeps the first remembered values. Nothing is remembered of a person's
  own expectation.

  It follows `get_and_lock_for_update`, and sets the given values once more on the locked row: one
  equal to what the person saw is no change of the row they read, but the forecast may have
  recalculated it since.
  """
  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, context) do
    # Before the write, not while building: a permission check builds the changeset of an empty record.
    Changeset.before_action(changeset, fn changeset ->
      expected = Ash.load!(changeset.data, :is_automatic, Ash.Context.to_opts(context))

      given =
        for field <- [:date, :amount],
            value = Changeset.get_argument(changeset, field),
            do: {field, value}

      if expected.is_automatic and given != [],
        do: changeset |> Changeset.force_change_attributes(Map.new(given)) |> mark(expected),
        else: changeset
    end)
  end

  defp mark(changeset, %{edited_at: nil} = expected) do
    Changeset.force_change_attributes(changeset, %{
      edited_at: DateTime.utc_now(:second),
      automatic_date: expected.date,
      automatic_amount: expected.amount
    })
  end

  defp mark(changeset, _edited), do: Changeset.force_change_attribute(changeset, :edited_at, DateTime.utc_now(:second))
end
