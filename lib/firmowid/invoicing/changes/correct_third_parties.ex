defmodule Firmowid.Invoicing.Changes.CorrectThirdParties do
  @moduledoc """
  Gives a correction the third parties of the invoice it corrects, unless it lists its own.

  The additional buyers stay as they were: FA(3) corrects a buyer's data only through
  `Podmiot2K`, which Firmowid does not write, and a wrong NIP of a buyer cannot be corrected at
  all, only cancelled with a correction to zero and issued again. A correction listing parties
  without additional buyers keeps the corrected invoice's; one listing them must list them
  unchanged. The other parties may be added, changed or removed.

  Runs after `Changes.PrepareCorrection`, which puts the corrected state in the context, and
  after `Changes.PrepareThirdParties`.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.Changes.PrepareThirdParties

  # What the document states about a party, which an additional buyer keeps.
  @stated_fields [
    :role,
    :share,
    :type,
    :tax_id,
    :internal_id,
    :country,
    :full_name,
    :given_name,
    :surname,
    :address,
    :mail_address,
    :mail_country,
    :email,
    :phone,
    :customer_number
  ]

  @doc "Copies the corrected invoice's parties or keeps its additional buyers in the given ones."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    case changeset.context[:invoice_reference] do
      %{third_parties: corrected} when is_list(corrected) ->
        corrected =
          Enum.map(corrected, &(&1 |> PrepareThirdParties.attributes() |> Map.delete(:id)))

        correct(changeset, corrected)

      # PrepareCorrection failed and already added its error.
      _reference ->
        changeset
    end
  end

  defp correct(changeset, corrected) do
    case Ash.Changeset.fetch_argument(changeset, :third_parties) do
      {:ok, given} when is_list(given) ->
        corrected_buyers = Enum.filter(corrected, &(&1.role == :co_buyer))

        case Enum.filter(given, &(&1.role == :co_buyer)) do
          [] ->
            set_parties(changeset, given ++ corrected_buyers)

          given_buyers ->
            if stated(given_buyers) == stated(corrected_buyers),
              do: changeset,
              else:
                Ash.Changeset.add_error(changeset,
                  field: :third_parties,
                  message:
                    gettext_noop(
                      "A correction cannot change the additional buyers. Correct the invoice to zero and issue a new one instead."
                    )
                )
        end

      _not_given ->
        set_parties(changeset, corrected)
    end
  end

  defp set_parties(changeset, parties) do
    parties =
      parties
      |> Enum.with_index()
      |> Enum.map(fn {party, index} -> Map.put(party, :index, index) end)

    Ash.Changeset.set_argument(changeset, :third_parties, parties)
  end

  defp stated(parties), do: parties |> Enum.map(&stated_party/1) |> Enum.sort()

  defp stated_party(party) do
    party
    |> Map.take(@stated_fields)
    |> Map.update!(:share, fn
      %Decimal{} = share -> Decimal.normalize(share)
      share -> share
    end)
  end
end
