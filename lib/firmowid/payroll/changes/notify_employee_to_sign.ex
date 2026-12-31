defmodule Firmowid.Payroll.Changes.NotifyEmployeeToSign do
  @moduledoc """
  Schedules the email asking the employee to sign a contract that waits for their signature,
  at 09:00 Warsaw time on `signed_at`, or at once when that moment has passed.
  """

  use Ash.Resource.Change

  alias Firmowid.Payroll.Workers.EmploymentContractEmailWorker

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, contract -> notify(contract) end)
  end

  defp notify(%{status: :pending_signature} = contract) do
    signed_at = contract.signed_at || Date.utc_today()

    warsaw_time = DateTime.new!(signed_at, ~T[09:00:00], "Europe/Warsaw")
    utc_time = DateTime.shift_zone!(warsaw_time, "Etc/UTC")

    scheduled_at = if DateTime.after?(utc_time, DateTime.utc_now()), do: utc_time

    with {:ok, _job} <-
           EmploymentContractEmailWorker.enqueue(
             contract.id,
             contract.organization_id,
             scheduled_at
           ),
         do: {:ok, contract}
  end

  defp notify(contract), do: {:ok, contract}
end
