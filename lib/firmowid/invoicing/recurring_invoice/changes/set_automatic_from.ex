defmodule Firmowid.Invoicing.RecurringInvoice.Changes.SetAutomaticFrom do
  @moduledoc """
  Turns automatic issuing on or off as the `automatic` argument says; without it nothing changes.

  It starts on the day it is turned on, so what was overdue before still waits for a person.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Firmowid.LocalDate

  @impl true
  def change(changeset, _opts, _context) do
    case Changeset.get_argument(changeset, :automatic) do
      nil -> changeset
      false -> Changeset.force_change_attribute(changeset, :automatic_from, nil)
      true -> turn_on(changeset)
    end
  end

  defp turn_on(changeset) do
    if Changeset.get_attribute(changeset, :automatic_from),
      do: changeset,
      else: Changeset.force_change_attribute(changeset, :automatic_from, LocalDate.today())
  end
end
