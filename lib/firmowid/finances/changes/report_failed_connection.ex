defmodule Firmowid.Finances.Changes.ReportFailedConnection do
  @moduledoc """
  Logs why the bank did not connect a cancelled requisition and reports the failure to Sentry.

  GoCardless sends the owner back with an error code and its description
  (https://docs.gocardless.com/docs/bank-account-data/statuses-and-error-code). The owner
  sees a message and can try again, so nothing crashes and nothing else would report it.
  Only `UserCancelledSession` is the owner's own choice; every other code means the bank or
  GoCardless failed, and that rings in Sentry.

  Sentry's privacy filter drops error messages, so the code, the bank (GoCardless institution
  id) and the status at which the requisition stopped go as tags and extra data. The requisition
  is read from GoCardless only for a reported failure, and the failure is reported even when
  that read fails.
  """
  use Ash.Resource.Change

  alias Firmowid.ErrorKind
  alias Firmowid.Finances.GoCardless.ApiClient
  alias Firmowid.Sentry

  require Logger

  defmodule BankConnectionError do
    @moduledoc "The Sentry event of a bank connection that GoCardless reported as failed."
    defexception [:error]

    @impl true
    def message(%{error: error}), do: "Bank connection failed: #{error}"
  end

  @owner_cancelled "UserCancelledSession"

  # Keeps :cancel an atomic update limited to a pending requisition, so a repeated return
  # finds nothing to cancel instead of failing the state machine transition.
  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}

  @impl true
  def change(changeset, _opts, _context) do
    # After the transaction, so the GoCardless request does not hold a database connection.
    # A requisition that was no longer pending was handled before and is not reported again.
    Ash.Changeset.after_transaction(changeset, fn
      changeset, {:ok, requisition} ->
        report_return_error(
          requisition.id,
          requisition.organization_id,
          Ash.Changeset.get_argument(changeset, :error),
          Ash.Changeset.get_argument(changeset, :details)
        )

        {:ok, requisition}

      _changeset, {:error, _error} = result ->
        result
    end)
  end

  @doc """
  Logs and reports the error GoCardless sent a requisition's owner back with. The organization is
  `nil` for a visitor of the sign-up flow, whose company does not exist yet.
  """
  @spec report_return_error(String.t(), String.t() | nil, String.t(), String.t() | nil) :: :ok
  def report_return_error(requisition_id, organization_id, error, details) do
    # Both values arrive in the URL the owner is sent back with, so they are bounded here.
    error = error_code(error)
    details = details(details)

    Logger.warning("Failed to connect to bank",
      requisition_id: requisition_id,
      error_kind: error,
      details: details
    )

    if error != @owner_cancelled, do: report(requisition_id, organization_id, error, details)

    :ok
  end

  defp report(requisition_id, organization_id, error, details) do
    remote = remote_requisition(requisition_id)

    Sentry.capture_exception(%BankConnectionError{error: error},
      event_source: :bank_connection,
      tags:
        reject_nil(%{
          source: "bank_connection",
          action: "connect",
          error_kind: error,
          institution_id: remote[:institution_id],
          organization_id: organization_id
        }),
      extra:
        reject_nil(%{
          requisition_id: requisition_id,
          details: details,
          status: remote[:status],
          agreement_id: remote[:agreement_id],
          lookup_error_kind: remote[:lookup_error_kind]
        })
    )
  end

  # The institution id names the bank (e.g. `PKO_BPKOPLPW`) and the status shows where the
  # connection stopped (e.g. `UA`, at the bank's login). The rest of the requisition, such as
  # its accounts, stays out of Sentry.
  defp remote_requisition(requisition_id) do
    case ApiClient.with_token_refresh(fn -> ApiClient.get_requisition(requisition_id) end) do
      {:ok, remote} ->
        %{
          institution_id: remote["institution_id"],
          status: remote["status"],
          agreement_id: remote["agreement"]
        }

      {:error, reason} ->
        %{lookup_error_kind: ErrorKind.classify(reason)}
    end
  end

  defp error_code(error) do
    if Regex.match?(~r/\A[A-Za-z]{1,64}\z/, error), do: error, else: "unexpected"
  end

  defp details(details) when is_binary(details), do: String.slice(details, 0, 200)
  defp details(nil), do: nil

  defp reject_nil(map), do: Map.reject(map, fn {_key, value} -> is_nil(value) end)
end
