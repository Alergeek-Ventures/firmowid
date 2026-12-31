defmodule Firmowid.Finances.GoCardless.ApiClient do
  @moduledoc """
  HTTP client for the GoCardless Bank Account Data API (v2).

  The functions calling the API return `{:ok, result}` or `{:error, reason}` where
  reason is one of the atoms defined in `handle_response/2`:

  - `:transport_error` — TCP/TLS failure (`Req.TransportError`)
  - `:server_error`    — HTTP 5xx response from GoCardless

  or `Firmowid.Finances.RequisitionLimitReached` once the month's connections are used up.
  """

  alias Firmowid.ErrorKind
  alias Firmowid.Finances.GoCardless.TokenManager
  alias Firmowid.Finances.RequisitionLimitReached

  require Logger

  @base_url "https://bankaccountdata.gocardless.com/api/v2"

  @bank_sync_timeout 1_500_000 * 4

  @access_valid_for_days 90

  @requisitions_page 100

  @doc """
  Lists available banking institutions for the given country code.
  """
  @spec get_available_institutions_for_country(String.t()) ::
          {:ok, list(map())} | {:error, term()}
  def get_available_institutions_for_country(country) do
    request(:get, "/institutions/?country=#{country}", :bank_data_institutions)
  end

  @doc """
  Fetches a single requisition by its GoCardless ID.
  """
  @spec get_requisition(String.t()) :: {:ok, map()} | {:error, term()}
  def get_requisition(requisition_id) do
    request(:get, "/requisitions/#{requisition_id}", :bank_data_requisition)
  end

  @doc """
  Lists every requisition of our GoCardless account, also the expired ones, which GoCardless keeps.
  """
  @spec list_requisitions() :: {:ok, list(map())} | {:error, term()}
  def list_requisitions, do: list_requisitions(0, [])

  defp list_requisitions(offset, pages) do
    path = "/requisitions/?limit=#{@requisitions_page}&offset=#{offset}"

    case request(:get, path, :bank_data_requisition) do
      {:ok, %{"next" => nil, "results" => results}} ->
        {:ok, Enum.concat([results | pages])}

      {:ok, %{"results" => results}} ->
        list_requisitions(offset + @requisitions_page, [results | pages])

      {:error, _reason} = error ->
        error
    end
  end

  @doc "For how many days the owner's consent lets us read the bank."
  @spec access_valid_for_days() :: pos_integer()
  def access_valid_for_days, do: @access_valid_for_days

  @doc """
  Creates an end-user agreement and a requisition for the given institution.
  Returns the full requisition body on success.
  """
  @spec create_requisition(String.t(), integer(), String.t()) ::
          {:ok, map()} | {:error, term()}
  def create_requisition(institution_id, max_transaction_days, redirect_url) do
    agreement = %{
      institution_id: institution_id,
      max_historical_days: min(max_transaction_days, 90),
      access_valid_for_days: @access_valid_for_days,
      access_scope: ["balances", "details", "transactions"]
    }

    with {:ok, %{"id" => agreement_id}} <-
           request(:post, "/agreements/enduser/", :bank_data_requisition, json: agreement) do
      requisition = %{
        redirect: redirect_url,
        institution_id: institution_id,
        agreement: agreement_id,
        user_language: "PL"
      }

      request(:post, "/requisitions/", :bank_data_requisition, json: requisition)
    end
  end

  @doc """
  Returns when the access granted with a requisition ends, or `nil` when GoCardless does not say.

  The agreement behind the requisition is valid for `access_valid_for_days` counted from the
  moment the owner accepted it at the bank.
  """
  @spec get_access_expiry(String.t()) :: {:ok, DateTime.t() | nil} | {:error, term()}
  def get_access_expiry(requisition_id) do
    with {:ok, %{"agreement" => agreement_id}} when is_binary(agreement_id) <-
           get_requisition(requisition_id),
         {:ok, %{"accepted" => accepted, "access_valid_for_days" => days}}
         when is_binary(accepted) and is_integer(days) <-
           request(:get, "/agreements/enduser/#{agreement_id}/", :bank_data_requisition),
         {:ok, accepted_at, _offset} <- DateTime.from_iso8601(accepted) do
      {:ok, DateTime.shift(accepted_at, day: days)}
    else
      {:ok, _without_acceptance} -> {:ok, nil}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Fetches institution details by GoCardless institution ID.
  """
  @spec get_institution(String.t()) :: {:ok, map()} | {:error, term()}
  def get_institution(go_cardless_institution_id) do
    request(:get, "/institutions/#{go_cardless_institution_id}", :bank_data_institution)
  end

  @doc """
  Fetches account details (name, IBAN, etc.) for a GoCardless account.
  Returns the nested `"account"` map from the response.
  """
  @spec get_account_details(String.t()) :: {:ok, map()} | {:error, term()}
  def get_account_details(gocardless_account_id) do
    case request(:get, "/accounts/#{gocardless_account_id}/details", :bank_data_requisition) do
      {:ok, %{"account" => account}} -> {:ok, account}
      {:ok, body} -> {:ok, body}
      error -> error
    end
  end

  @doc """
  Fetches account metadata (status, institution_id, etc.) for a GoCardless account.
  """
  @spec get_account_status(String.t()) :: {:ok, map()} | {:error, term()}
  def get_account_status(gocardless_account_id) do
    request(:get, "/accounts/#{gocardless_account_id}", :bank_data_account)
  end

  @doc """
  Fetches all account details for accounts linked to a requisition.
  Enriches each account with status, details, and institution info.
  """
  @spec get_accounts_for_requisition(String.t()) :: {:ok, list(map())} | {:error, term()}
  def get_accounts_for_requisition(requisition_id) do
    with {:ok, requisition_body} <- get_requisition(requisition_id) do
      results =
        requisition_body
        |> Map.get("accounts", [])
        |> Enum.map(&fetch_enriched_account/1)

      case Enum.find(results, &match?({:error, _}, &1)) do
        {:error, _} = error -> error
        nil -> {:ok, Enum.map(results, fn {:ok, account} -> account end)}
      end
    end
  end

  defp fetch_enriched_account(account_id) do
    with {:ok, account_response} <- get_account_status(account_id),
         {:ok, account_details} <- get_account_details(account_id),
         {:ok, institution} <- get_institution(account_response["institution_id"]) do
      {:ok,
       account_response
       |> Map.merge(account_details)
       |> Map.put("institution", institution)}
    end
  end

  @doc """
  Fetches the transactions of a GoCardless account: the booked ones and those the bank has not booked
  yet (`pending`), which some banks never report.
  Uses extended timeouts since bank APIs can be slow.

  A bank lets an account's transactions be fetched only a few times a day. `limited_until` is
  when it allows the next fetch, set once this one used up the limit. A fetch above the limit
  returns `{:error, {:rate_limited, limited_until}}`.
  """
  @spec get_transactions_for_account(String.t()) ::
          {:ok, %{booked: list(map()), pending: list(map()), limited_until: DateTime.t() | nil}}
          | {:error, term()}
  def get_transactions_for_account(account_id) do
    options = [
      receive_timeout: @bank_sync_timeout,
      connect_options: [timeout: @bank_sync_timeout],
      max_retries: 1
    ]

    path = "/accounts/#{account_id}/transactions"
    response = send_request(:get, path, :bank_data_transactions, options)

    case handle_response(response, "GET #{path}") do
      {:ok, %{"transactions" => %{"booked" => booked} = transactions}} ->
        {:ok,
         %{
           booked: booked,
           pending: transactions["pending"] || [],
           limited_until: limited_until(response)
         }}

      {:ok, _unexpected_body} ->
        {:error, :unexpected_response}

      {:error, :rate_limited} ->
        case limited_until(response) do
          nil -> {:error, :rate_limited}
          limited_until -> {:error, {:rate_limited, limited_until}}
        end

      error ->
        error
    end
  end

  # GoCardless reports the account's daily limit in the headers of a successful fetch, and in
  # the text of a refusal, e.g. "Please try again in 6321 seconds".
  defp limited_until({:ok, %Req.Response{status: 429, body: %{"detail" => detail}}}) when is_binary(detail) do
    case Regex.run(~r/try again in (\d+) seconds/, detail) do
      [_text, seconds] -> seconds_from_now(seconds)
      nil -> nil
    end
  end

  defp limited_until({:ok, %Req.Response{} = response}) do
    with ["0"] <- Req.Response.get_header(response, "http_x_ratelimit_account_success_remaining"),
         [seconds] <- Req.Response.get_header(response, "http_x_ratelimit_account_success_reset") do
      seconds_from_now(seconds)
    else
      _limit_not_used_up -> nil
    end
  end

  defp seconds_from_now(seconds) do
    DateTime.shift(DateTime.utc_now(:second), second: String.to_integer(seconds))
  end

  @doc """
  Deletes a requisition and its associated agreement from GoCardless.
  Keeps the original top-level error contract for existing callers, including
  `with_token_refresh/1` and the scheduled requisition cleanup action.
  """
  @spec delete_requisition(String.t()) :: {:ok, map()} | {:error, term()}
  def delete_requisition(requisition_id) do
    case delete_requisition(requisition_id, false) do
      {:error, {step, _agreement_id, reason}}
      when step in [:requisition_deletion_failed, :agreement_deletion_failed] ->
        {:error, reason}

      result ->
        result
    end
  end

  @doc """
  Deletes both GoCardless resources with step-local token refresh.

  Unlike `delete_requisition/1`, errors after fetching the requisition include
  the agreement ID. A failed agreement deletion retries only that agreement,
  never the already-deleted requisition.
  """
  @spec delete_requisition_detailed(String.t()) :: {:ok, map()} | {:error, term()}
  def delete_requisition_detailed(requisition_id), do: delete_requisition(requisition_id, true)

  defp delete_requisition(requisition_id, refresh?) do
    with {:ok, requisition_body} <-
           maybe_refresh(fn -> get_requisition(requisition_id) end, refresh?) do
      agreement_id = requisition_body["agreement"]

      case maybe_refresh(fn -> delete_remote("requisitions", requisition_id) end, refresh?) do
        {:ok, _} ->
          case maybe_refresh(fn -> delete_remote("agreements", agreement_id) end, refresh?) do
            {:ok, _} -> {:ok, requisition_body}
            # Deleting a requisition already takes its agreement with it.
            {:error, :not_found} -> {:ok, requisition_body}
            {:error, reason} -> {:error, {:agreement_deletion_failed, agreement_id, reason}}
          end

        {:error, reason} ->
          {:error, {:requisition_deletion_failed, agreement_id, reason}}
      end
    end
  end

  defp delete_remote(resource, id) do
    request(:delete, "/#{resource}/#{id}", :bank_data_requisition)
  end

  defp maybe_refresh(operation, true), do: with_token_refresh(operation)
  defp maybe_refresh(operation, false), do: operation.()

  @doc """
  Wraps an API call with a single token-refresh retry on `:unauthorized`.

  If the wrapped function returns `{:error, :unauthorized}`, refreshes the
  access token via `TokenManager.refresh_now/0` and retries once. All other
  results (including `{:error, :expired_eua}`) pass through unchanged.

  ## Example

      ApiClient.with_token_refresh(fn ->
        ApiClient.get_transactions_for_account(account_id)
      end)
  """
  @spec with_token_refresh((-> {:ok, term()} | {:error, term()})) ::
          {:ok, term()} | {:error, term()}
  def with_token_refresh(fun) when is_function(fun, 0) do
    case fun.() do
      {:error, :unauthorized} ->
        case TokenManager.refresh_now() do
          nil -> {:error, :token_refresh_failed}
          _token -> fun.()
        end

      other ->
        other
    end
  end

  # Sends an authorized request; in tests the Req.Test stub named by `stub`
  # (config :firmowid, :bank_data_api_client) answers it.
  defp request(method, path, stub, options \\ []) do
    method
    |> send_request(path, stub, options)
    |> handle_response("#{method |> Atom.to_string() |> String.upcase()} #{path}")
  end

  defp send_request(method, path, stub, options) do
    [method: method, url: @base_url <> path, auth: {:bearer, get_access_token!()}]
    |> Keyword.merge(options)
    |> Req.request(mock_data(stub))
  end

  # --- Shared response handler ---

  # Maps HTTP responses to consistent {:ok, body} | {:error, reason} tuples and logs
  # every refusal with what GoCardless said about it.
  @spec handle_response({:ok, Req.Response.t()} | {:error, term()}, String.t()) ::
          {:ok, term()} | {:error, term()}
  defp handle_response({:ok, %Req.Response{status: status, body: body}}, _operation) when status in [200, 201] do
    {:ok, body}
  end

  defp handle_response({:ok, %Req.Response{status: status, body: body}}, operation) do
    reason = error_reason(status, body)
    error_kind = ErrorKind.classify(reason)

    Logger.warning(
      "GoCardless API error: status=#{status} error_kind=#{error_kind}",
      [operation: operation, error_kind: error_kind] ++ error_details(body)
    )

    {:error, reason}
  end

  defp handle_response({:error, %Req.TransportError{} = error}, operation) do
    Logger.warning("GoCardless API transport error: error_kind=#{ErrorKind.classify(error)}",
      operation: operation
    )

    {:error, :transport_error}
  end

  defp handle_response({:error, reason}, operation) do
    Logger.warning("GoCardless API request failed: error_kind=#{ErrorKind.classify(reason)}",
      operation: operation
    )

    {:error, {:request_failed, reason}}
  end

  # Covers all status codes from the GoCardless Bank Account Data API OpenAPI spec.
  defp error_reason(400, _body), do: :bad_request

  defp error_reason(401, %{"summary" => summary}) when is_binary(summary) do
    if String.contains?(summary, "End User Agreement (EUA)") and
         String.contains?(summary, "has expired") do
      :expired_eua
    else
      :unauthorized
    end
  end

  defp error_reason(401, _body), do: :unauthorized
  # An exception, because Ash turns an atom into an unknown error the screens cannot tell apart.
  defp error_reason(402, _body), do: RequisitionLimitReached.exception([])
  defp error_reason(403, _body), do: :forbidden
  defp error_reason(404, _body), do: :not_found

  # A 409 means either a suspended account, which needs a new connection, or one the bank
  # is still processing, which only needs time. Only the error summary tells them apart.
  defp error_reason(409, body), do: conflict_reason(body)
  defp error_reason(429, _body), do: :rate_limited
  defp error_reason(status, _body) when status >= 500 and status < 600, do: :server_error
  defp error_reason(status, _body), do: {:unexpected_status, status}

  # GoCardless explains a refusal in `summary` and `detail`. A validation error nests
  # them under the rejected field and a gateway error may not be JSON, so such a body
  # is logged whole.
  defp error_details(%{"summary" => summary} = body), do: [summary: summary, details: body["detail"]]

  defp error_details(body), do: [details: inspect(body, printable_limit: 2_000)]

  # --- Helpers ---

  defp conflict_reason(%{"summary" => summary}) when is_binary(summary) do
    summary = String.downcase(summary)

    cond do
      String.contains?(summary, "suspended") -> :account_suspended
      String.contains?(summary, "processing") -> :account_processing
      true -> :conflict
    end
  end

  defp conflict_reason(_body), do: :conflict

  defp mock_data(key), do: Application.get_env(:firmowid, :bank_data_api_client, [])[key] || []

  defp get_access_token! do
    cond do
      Application.get_env(:firmowid, :bank_data_api_client) ->
        "fake_access_token"

      token = TokenManager.get_access_token() ->
        token

      true ->
        raise "Access token is not set"
    end
  end
end
