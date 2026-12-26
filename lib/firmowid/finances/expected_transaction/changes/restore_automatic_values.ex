defmodule Firmowid.Finances.ExpectedTransaction.Changes.RestoreAutomaticValues do
  @moduledoc "Returns an edited expectation to the date and amount its automation had set, and to that automation."
  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(%{data: %{edited_at: nil}} = changeset, _opts, _context), do: changeset

  def change(%{data: expected} = changeset, _opts, _context) do
    Changeset.force_change_attributes(changeset, %{
      date: expected.automatic_date,
      amount: expected.automatic_amount,
      edited_at: nil,
      automatic_date: nil,
      automatic_amount: nil
    })
  end
end
