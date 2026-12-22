defmodule Firmowid.Finances.Validations.SyncableNow do
  @moduledoc """
  Validates that a bank account may be synchronized at this moment: it has a working bank
  connection and the bank's daily limit is not used up.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.TimeFormatter

  @impl true
  def validate(%{data: bank_account}, _opts, context) do
    bank_account = Ash.load!(bank_account, [:syncable?], Ash.Context.to_opts(context))

    cond do
      not bank_account.syncable? ->
        {:error,
         InvalidAttribute.exception(
           field: :requisition_id,
           message: gettext_noop("This account has no active bank connection, so it cannot be synchronized.")
         )}

      limited?(bank_account) ->
        {:error,
         InvalidAttribute.exception(
           field: :sync_limited_until,
           message:
             gettext_noop("The bank's daily synchronization limit is used up. You can synchronize again after %{time}."),
           vars: [time: TimeFormatter.format_local_datetime(bank_account.sync_limited_until)]
         )}

      true ->
        :ok
    end
  end

  @doc "Tells whether the bank's daily limit still blocks the synchronization of an account."
  def limited?(%{sync_limited_until: nil}), do: false
  def limited?(%{sync_limited_until: until}), do: DateTime.after?(until, DateTime.utc_now())
end
