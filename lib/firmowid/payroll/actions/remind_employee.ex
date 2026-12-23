defmodule Firmowid.Payroll.Actions.RemindEmployee do
  @moduledoc """
  Queues an email reminding an employee of what they owe the company, at most once in the days of
  `Firmowid.Payroll.Workers.EmployeeReminderWorker.interval_days/0`.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Payroll.Workers.EmployeeReminderWorker

  @impl true
  def run(%{arguments: %{about: about, record_id: record_id}, tenant: organization_id}, _opts, _context) do
    case EmployeeReminderWorker.enqueue(about, record_id, organization_id) do
      {:ok, %Oban.Job{conflict?: true}} -> {:ok, :sent_recently}
      {:ok, %Oban.Job{}} -> {:ok, :sent}
      {:error, error} -> {:error, error}
    end
  end
end
