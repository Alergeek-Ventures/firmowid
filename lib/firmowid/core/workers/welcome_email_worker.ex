defmodule Firmowid.Core.Workers.WelcomeEmailWorker do
  @moduledoc """
  Sends the welcome email to the owner of a just created organization.

  Enqueued when the organization is created and run an hour later, so the email
  shows which of the KSeF and bank connections work by then and which still wait. An account is welcomed once, also when it creates another company.
  """

  use Oban.Worker,
    queue: :notification_emails,
    max_attempts: 3,
    unique: [keys: [:user_id], period: :infinity, states: :all]

  alias Firmowid.Core
  alias Firmowid.Core.WelcomeEmail
  alias Firmowid.Finances
  alias Firmowid.Ksef
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @delay_seconds 60 * 60

  @doc """
  Enqueues the welcome email to `user_id`, the owner of `organization_id`, who gave
  `owner_name` when creating it.
  """
  @spec enqueue(Ash.UUID.t(), Ash.UUID.t(), String.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(organization_id, user_id, owner_name) do
    %{"organization_id" => organization_id, "user_id" => user_id, "owner_name" => owner_name}
    |> new(schedule_in: @delay_seconds)
    |> Firmowid.Oban.insert(organization_id: organization_id)
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id, "user_id" => user_id} = args}) do
    scope = scope(organization_id)

    with {:ok, organization} when not is_nil(organization) <-
           Core.get_organization(organization_id, scope: scope, not_found_error?: false),
         {:ok, user} when not is_nil(user) <-
           Core.get_user(user_id, scope: scope, not_found_error?: false),
         {:ok, status} <- status(scope),
         {:ok, _email} <-
           WelcomeEmail.deliver(
             to_string(user.email),
             args["owner_name"],
             organization,
             status
           ) do
      :ok
    else
      # The company or the account was deleted within the hour.
      {:ok, nil} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp status(scope) do
    with {:ok, %{status: ksef}} <- Ksef.connection_status(scope: scope),
         {:ok, accounts} <- Finances.list_bank_accounts(scope: scope) do
      {:ok,
       %{
         ksef: ksef_status(ksef),
         # An account added by hand brings no transfers.
         bank: if(Enum.any?(accounts, & &1.institution_id), do: :connected, else: :missing)
       }}
    end
  end

  defp ksef_status(:connected), do: :connected
  defp ksef_status(:connecting), do: :connecting
  defp ksef_status(status) when status in [:disconnected, :expired], do: :missing

  defp scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :welcome_notifier},
      tenant: organization_id
    }
  end
end
