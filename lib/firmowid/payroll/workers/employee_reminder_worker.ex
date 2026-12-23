defmodule Firmowid.Payroll.Workers.EmployeeReminderWorker do
  @moduledoc """
  Emails an employee the reminder an admin sent from the inbox: of a contract waiting for their
  signature, or of the bank account number missing from their profile. Nothing goes out once the
  matter is settled, or to someone who left the company or closed their account.
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 3

  alias Firmowid.Core
  alias Firmowid.Payroll
  alias Firmowid.Payroll.EmploymentContractEmails
  alias Firmowid.Payroll.PayoutDetailsEmail
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @interval_days 3

  @doc "How many days have to pass before the same reminder can be sent again."
  @spec interval_days() :: pos_integer()
  def interval_days, do: @interval_days

  @doc "Queues the reminder; the job comes back with `conflict?: true` when one went out lately."
  @spec enqueue(:contract | :payout_details, Ash.UUID.t(), Ash.UUID.t()) ::
          {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(about, record_id, organization_id) do
    %{about: about, record_id: record_id, organization_id: organization_id}
    |> new(
      unique: [
        period: {@interval_days, :days},
        keys: [:organization_id, :about, :record_id],
        states: :successful
      ]
    )
    |> Firmowid.Oban.insert(organization_id: organization_id)
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"about" => about, "record_id" => record_id, "organization_id" => organization_id}}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :employment_contract_notifier},
      tenant: organization_id
    }

    remind(about, record_id, scope)
  end

  defp remind("contract", contract_id, scope) do
    case Payroll.get_employment_contract(contract_id,
           scope: scope,
           load: [member: :user],
           not_found_error?: false
         ) do
      {:ok, %{status: :pending_signature, member: %{archived_at: nil, user: %{}} = member} = contract} ->
        EmploymentContractEmails.deliver_pending_signature(member, contract)

      {:ok, _settled_or_gone} ->
        :ok

      {:error, error} ->
        {:error, error}
    end
  end

  defp remind("payout_details", member_id, scope) do
    case Core.get_member(member_id, scope: scope, load: [:user], not_found_error?: false) do
      {:ok, %{bank_account_number: nil, archived_at: nil, user: %{} = user}} ->
        PayoutDetailsEmail.deliver(user)

      {:ok, _settled_or_gone} ->
        :ok

      {:error, error} ->
        {:error, error}
    end
  end
end
