defmodule Firmowid.Core.Services.PosthogSupportClient do
  @moduledoc """
  PostHog Support (Conversations) REST API, authorized with a personal API key that
  holds the `ticket:write` scope.

  A support request becomes an email ticket: `compose/1` emails its first message
  from the project's support address, so replies written in the PostHog inbox reach
  the customer by email and their answers come back to the same ticket. A private
  note carries what the team needs and the customer never sees.
  """

  @doc """
  Creates an email ticket and emails its first message to the customer. PostHog
  returns the same ticket for an identical request repeated shortly after.
  """
  @spec compose(map()) :: {:ok, %{id: String.t(), number: integer()}} | {:error, term()}
  def compose(params) do
    case request(:post, "tickets/compose/", params) do
      {:ok, %{status: status, body: %{"id" => id, "ticket_number" => number}}}
      when status in [200, 201] ->
        {:ok, %{id: id, number: number}}

      {:ok, response} ->
        {:error, http_error(response)}

      {:error, _reason} = error ->
        error
    end
  end

  @doc "Adds a note only the team sees to the ticket."
  @spec add_note(String.t(), String.t()) :: :ok | {:error, term()}
  def add_note(ticket_id, markdown) do
    case request(:post, "tickets/#{ticket_id}/notes/", %{message: markdown}) do
      {:ok, %{status: status}} when status in [200, 201] -> :ok
      {:ok, response} -> {:error, http_error(response)}
      {:error, _reason} = error -> error
    end
  end

  # PostHog explains a refusal in `detail`, e.g. "Email channel is not enabled."
  defp http_error(%{status: status, body: %{"detail" => detail}}), do: {:posthog_support_http_error, status, detail}

  defp http_error(%{status: status}), do: {:posthog_support_http_error, status}

  @doc "Links the PostHog recording of a browser session; nil without the Support configuration."
  @spec replay_url(String.t()) :: String.t() | nil
  def replay_url(session_id) do
    case Application.get_env(:firmowid, :posthog_support) do
      nil -> nil
      config -> "#{config[:host]}/project/#{config[:project_id]}/replay/#{session_id}"
    end
  end

  defp request(method, path, body) do
    case Application.get_env(:firmowid, :posthog_support) do
      nil ->
        {:error, :posthog_support_not_configured}

      config ->
        Req.request(
          method: method,
          url: "#{config[:host]}/api/projects/#{config[:project_id]}/conversations/#{path}",
          auth: {:bearer, config[:api_key]},
          json: body,
          retry: false
        )
    end
  end
end
