defmodule Firmowid.Finances.RequisitionLimitReached do
  @moduledoc """
  GoCardless refused a new bank connection, because our account used up the month's connections.
  The connected banks keep synchronizing; a new one can be connected in the next calendar month.
  """
  use Splode.Error, fields: [], class: :invalid

  @impl true
  def message(_error), do: "The month's limit of bank connections is reached"
end
