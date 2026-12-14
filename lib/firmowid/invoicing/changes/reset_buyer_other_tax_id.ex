defmodule Firmowid.Invoicing.Changes.ResetBuyerOtherTaxId do
  @moduledoc """
  Clears `buyer_other_tax_id` when the buyer's tax ID, country, type or PESEL changes and the
  action is not given the mark with them.

  The mark describes the kind of one buyer's tax ID, so it must not outlive that number: an edit
  that names another buyer, or another number, starts from the kind its country gives. A mark
  given again with its current value still counts as given, so it is read from the action's
  params and its `input` argument too, as Ash records no change for it. A no-op for the actions
  that leave the buyer alone, which makes it safe in a global `changes` block.
  """
  use Ash.Resource.Change

  @identity [:buyer_id, :buyer_country, :buyer_type, :buyer_pesel]

  @impl true
  def change(changeset, _opts, _context) do
    if reset?(changeset),
      do: Ash.Changeset.force_change_attribute(changeset, :buyer_other_tax_id, false),
      else: changeset
  end

  @impl true
  def atomic(changeset, _opts, _context) do
    if reset?(changeset),
      do: {:atomic, %{buyer_other_tax_id: expr(false)}},
      else: {:ok, changeset}
  end

  defp reset?(changeset) do
    Enum.any?(@identity, &Ash.Changeset.changing_attribute?(changeset, &1)) and
      not given?(changeset)
  end

  defp given?(changeset) do
    Ash.Changeset.changing_attribute?(changeset, :buyer_other_tax_id) or
      given_in?(changeset.params) or
      given_in?(Ash.Changeset.get_argument(changeset, :input))
  end

  defp given_in?(%{} = params),
    do: Enum.any?([:buyer_other_tax_id, "buyer_other_tax_id"], &(Map.get(params, &1) in [true, false, "true", "false"]))

  defp given_in?(_params), do: false
end
