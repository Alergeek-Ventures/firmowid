defmodule Firmowid.Payroll.Changes.AddContractByHand do
  @moduledoc """
  Marks a contract added without a document as signed, and records the given hourly rate when
  the member has no rate yet. With a rate already recorded the given one is ignored, so that
  no second rate appears.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias Firmowid.Payroll
  alias Firmowid.Payroll.Changes.RecordContractRate

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> Changeset.force_change_attribute(:status, :signed)
    |> Changeset.before_action(&with_rate(&1, context))
  end

  defp with_rate(changeset, context) do
    member_id = Changeset.get_attribute(changeset, :member_id)
    rate = Changeset.get_argument(changeset, :hourly_rate)

    if is_nil(rate) or rated?(member_id, context) do
      changeset
    else
      changeset
      |> Changeset.force_change_attribute(:salary, Money.new!(:PLN, rate))
      |> Changeset.force_change_attribute(:hourly_rate_confirmed, true)
      |> Changeset.after_action(fn _changeset, contract ->
        starts_at = RecordContractRate.midnight(contract.starts_at)

        with {:ok, _salary} <- RecordContractRate.put(contract, rate, starts_at, context),
             do: {:ok, contract}
      end)
    end
  end

  defp rated?(member_id, context) do
    Payroll.list_salaries!(%{member_id: member_id}, Ash.Context.to_opts(context)) != []
  end
end
