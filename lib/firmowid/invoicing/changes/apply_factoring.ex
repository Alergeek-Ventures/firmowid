defmodule Firmowid.Invoicing.Changes.ApplyFactoring do
  @moduledoc """
  Applies the organization's factoring agreement to a new invoice.

  When the agreement covers the invoice's buyer, the invoice names the factor as a third party
  (FA(3) `Podmiot3` role 1) with the factor's account (`RachunekBankowyFaktora`) and its note starts
  with the agreement's cession note, unless it already contains it. Otherwise it names no factor and
  its note loses the cession note, as when a draft's buyer changes.
  The factor always comes from the agreement, never from the input, so a draft finalized after the
  agreement changed states the current one.

  Runs after `Changes.PrepareThirdParties` and `Changes.BindInvoiceCounterparty`, which tell the
  parties and the buyer.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Changes.PrepareThirdParties
  alias Firmowid.Invoicing.FactoringAgreement
  alias Firmowid.Invoicing.Types.ThirdPartyInput

  @doc "Puts the agreement's factor and cession note on the invoice, or removes a factor it does not cover."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    opts = Ash.Context.to_opts(context)

    with {:ok, agreement} <-
           FactoringAgreement.current(Keyword.put(opts, :load, [:factor, :buyers])),
         {:ok, parties, given?} <- parties(changeset, opts) do
      factor =
        if covers?(agreement, Ash.Changeset.get_attribute(changeset, :counterparty_id)),
          do: agreement

      changeset
      |> put_factor(parties, given?, factor)
      |> put_cession_note(agreement, factor != nil)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp parties(changeset, opts) do
    case Ash.Changeset.fetch_argument(changeset, :third_parties) do
      {:ok, parties} when is_list(parties) ->
        {:ok, parties, true}

      _unchanged when changeset.action_type == :update ->
        with {:ok, invoice} <- Ash.load(changeset.data, [:third_parties], opts) do
          {:ok, Enum.map(invoice.third_parties, &PrepareThirdParties.attributes/1), false}
        end

      _unchanged ->
        {:ok, [], false}
    end
  end

  defp covers?(nil, _buyer_id), do: false
  defp covers?(%{applies_to: :all_buyers}, _buyer_id), do: true
  defp covers?(agreement, buyer_id), do: Enum.any?(agreement.buyers, &(&1.id == buyer_id))

  defp put_factor(changeset, parties, given?, agreement) do
    {factors, others} = Enum.split_with(parties, &(&1.role == :factor))
    wanted = if agreement, do: [factor_party(agreement)], else: []

    # Saved parties that already name the agreement's factor stay as they are.
    if given? or stated(factors) != stated(wanted) do
      parties =
        (others ++ wanted)
        |> Enum.with_index()
        |> Enum.map(fn {party, index} -> Map.put(party, :index, index) end)

      Ash.Changeset.set_argument(changeset, :third_parties, parties)
    else
      changeset
    end
  end

  defp factor_party(agreement) do
    agreement.factor
    |> ThirdPartyInput.from_counterparty(%{
      role: :factor,
      account_number: agreement.account_number,
      account_swift: agreement.account_swift,
      bank_name: agreement.bank_name,
      send_email: false
    })
    |> PrepareThirdParties.attributes()
  end

  defp stated(parties), do: Enum.map(parties, &Map.drop(&1, [:id, :index]))

  defp put_cession_note(changeset, %FactoringAgreement{cession_note: cession_note}, covered?)
       when is_binary(cession_note) do
    note = Ash.Changeset.get_attribute(changeset, :invoice_note) || ""
    cession_note = String.trim(cession_note)

    cond do
      covered? and not String.contains?(note, cession_note) ->
        Ash.Changeset.change_attribute(changeset, :invoice_note, join_notes([cession_note, note]))

      # A draft whose buyer the agreement no longer covers loses the note with the factor.
      not covered? and String.contains?(note, cession_note) ->
        Ash.Changeset.change_attribute(
          changeset,
          :invoice_note,
          join_notes(String.split(note, cession_note))
        )

      true ->
        changeset
    end
  end

  defp put_cession_note(changeset, _agreement, _covered?), do: changeset

  defp join_notes(notes) do
    case notes |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) |> Enum.join("\n\n") do
      "" -> nil
      note -> note
    end
  end
end
