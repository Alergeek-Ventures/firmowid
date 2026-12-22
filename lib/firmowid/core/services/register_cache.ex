defmodule Firmowid.Core.Services.RegisterCache do
  @moduledoc """
  Keeps the answers of the public registers (KRS, CEIDG, GUS, a buyer's details from the
  VAT white list) in memory for the whole node, so that asking about the same business
  again, from any organization, takes nothing from the registers' request limits
  (`RegisterRateLimiter`). Callers asking the same thing at the same time share one request.

  The VAT status is not kept here: it must be the current one.
  """

  @cache :registers

  # Shorter than a day, so that the daily NIP check (`VatIdCheckWorker`) never reads the
  # previous day's answers.
  @found_for to_timeout(hour: 12)
  # A business may have just been registered.
  @absent_for to_timeout(hour: 1)

  @doc """
  Returns the answer kept under `key`, else that of `request`, kept for 12 hours, or for
  an hour when the register does not know the business. An error is not kept.
  """
  @spec fetch(tuple(), (-> {:ok, answer} | {:error, term()})) :: {:ok, answer} | {:error, term()}
        when answer: term()
  def fetch(key, request) do
    # Tests turn it off.
    if Application.get_env(:firmowid, :register_cache, true),
      do: fetch_kept(key, request),
      else: request.()
  end

  defp fetch_kept(key, request) do
    case Cachex.fetch(@cache, key, fn -> keep(request.()) end) do
      # The request crashed.
      {:error, _reason} = error -> error
      {_kept_or_not, answer} -> answer
    end
  end

  defp keep({:ok, answer} = result), do: {:commit, result, expire: expire(answer)}
  defp keep({:error, _reason} = error), do: {:ignore, error}

  defp expire(absent) when absent in [nil, [], :not_found] or absent == %{}, do: @absent_for
  defp expire(_found), do: @found_for
end
