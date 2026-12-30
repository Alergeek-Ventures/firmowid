defmodule Firmowid.Core.Member.Changes.DateBankAccount do
  @moduledoc """
  Keeps `bank_account_imported_on`: the day a document brought the account number. It is cleared
  once the number changes by other means or an admin saves the transfer details, and stays when a
  save only submits the same number.
  """

  use Ash.Resource.Change

  alias Ash.Changeset

  @impl true
  def change(changeset, _opts, _context) do
    cond do
      date = Changeset.get_argument(changeset, :bank_account_document_on) ->
        Changeset.force_change_attribute(changeset, :bank_account_imported_on, date)

      Changeset.get_argument(changeset, :bank_account_checked?) || new_number?(changeset) ->
        Changeset.force_change_attribute(changeset, :bank_account_imported_on, nil)

      true ->
        changeset
    end
  end

  defp new_number?(changeset),
    do: compact(Changeset.get_attribute(changeset, :bank_account_number)) != compact(changeset.data.bank_account_number)

  defp compact(number) when is_binary(number), do: number |> String.replace(~r/\s/u, "") |> String.upcase()

  defp compact(number), do: number
end
