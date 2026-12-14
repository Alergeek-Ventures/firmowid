defmodule Firmowid.Timetracker.Actions.NotifyAdminsAboutLeaveRequest do
  @moduledoc """
  Emails active organization admins about a newly created leave request.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Degradation
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.LeaveRequestEmails

  require Logger

  @impl true
  def run(%{arguments: %{signal: signal}}, _opts, _context) do
    leave_request_id = signal.leave_request_id
    scope = scope(signal.organization_id)

    Logger.info("Sending leave request admin emails leave_request_id=#{leave_request_id}")

    case Timetracker.get_leave_request(leave_request_id,
           scope: scope,
           load: [member: :user, blob: [:url]],
           not_found_error?: false
         ) do
      {:ok, nil} ->
        Logger.warning("Leave request not found leave_request_id=#{leave_request_id}")
        :ok

      {:ok, leave_request} ->
        attachment = fetch_attachment(leave_request.blob)
        notify_admins(leave_request, attachment, scope)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :leave_notifier},
      tenant: organization_id
    }
  end

  defp notify_admins(leave_request, attachment, scope) do
    # A member whose account was closed has no user to exclude from the admins.
    query =
      case leave_request.member.user_id do
        nil -> []
        user_id -> [filter: [id: [not_eq: user_id]]]
      end

    admins =
      Core.list_users!(%{status: :active, role: :admin}, query: query, scope: scope)

    if Enum.empty?(admins) do
      Logger.info("No admin recipients for leave request leave_request_id=#{leave_request.id}")
      :ok
    else
      with {:ok, _email} <-
             LeaveRequestEmails.deliver_new_leave_request(
               admins,
               leave_request,
               attachment,
               leave_request.member
             ),
           do: :ok
    end
  end

  defp fetch_attachment(nil), do: nil

  defp fetch_attachment(%{url: url, original_filename: filename} = blob) do
    case Req.get(url) do
      {:ok, %{status: 200, body: body}} ->
        Swoosh.Attachment.new({:data, body},
          filename: filename || "zalacznik",
          content_type: mime_from_blob(blob)
        )

      # The admins still get the request, without its attachment.
      {:ok, %{status: status}} ->
        Degradation.report({:http_status, status}, :leave_request_attachment)
        nil

      {:error, reason} ->
        Degradation.report(reason, :leave_request_attachment)
        nil
    end
  end

  defp mime_from_blob(%{original_filename: filename, blob_path: blob_path}) do
    Enum.find_value([filename, blob_path], "application/octet-stream", fn path ->
      case path && MIME.from_path(path) do
        nil -> nil
        "application/octet-stream" -> nil
        mime -> mime
      end
    end)
  end
end
