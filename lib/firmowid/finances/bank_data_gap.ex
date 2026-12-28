defmodule Firmowid.Finances.BankDataGap do
  @moduledoc """
  Tells an AI model when the bank data it reads is incomplete, so it does not take a transfer
  Firmowid has not fetched for one that never came: no bank is connected, a connection stopped, or
  the last successful synchronization is old. MCP adds the sentence to its answers about payments,
  the in-app assistant to its instructions.

  A tool that tells by itself how fresh the bank data is takes the accounts and the rule from here, so
  that one conversation never gets two answers.
  """

  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  # The accounts synchronize every two days, so a longer pause means a synchronization is missing.
  @fresh_days 3

  @doc """
  Returns the sentence for the model, with the address where an administrator connects a bank, or
  nil when every connected account is up to date or the actor may not see payments.
  """
  @spec notice(String.t(), Scope.t()) :: String.t() | nil
  def notice(settings_url, scope) do
    if Finances.can_list_transactions?(scope) and Finances.can_list_bank_accounts?(scope) do
      scope |> connected_accounts() |> describe(settings_url)
    end
  end

  @doc "Returns the accounts Firmowid fetches from a bank, ready for `gap?/2`; one added by hand never synchronizes."
  @spec connected_accounts(Scope.t()) :: [BankAccount.t()]
  def connected_accounts(scope) do
    [scope: scope, load: [:syncable?, :sync_stopped?, :latest_successful_sync_at]]
    |> Finances.list_bank_accounts!()
    |> Enum.filter(&connected?/1)
  end

  @doc "Tells whether the account's transfers are fetched from its bank; a hand-added one gets none."
  @spec connected?(BankAccount.t()) :: boolean()
  def connected?(account), do: not is_nil(account.gocardless_id)

  @doc "Tells whether recent transfers of a connected account are missing in Firmowid."
  @spec gap?(BankAccount.t(), Date.t()) :: boolean()
  def gap?(account, today \\ LocalDate.today())
  def gap?(%{sync_stopped?: true}, _today), do: true
  def gap?(%{suspended_by_plan_at: %DateTime{}}, _today), do: true
  def gap?(%{latest_successful_sync_at: nil}, _today), do: true

  def gap?(%{latest_successful_sync_at: synced_at}, today),
    do: synced_at |> LocalDate.of() |> Date.before?(Date.add(today, -@fresh_days))

  defp describe([], settings_url) do
    "No bank is connected to Firmowid, so it does not know which transfers arrived or which invoices are paid. " <>
      "An administrator connects a bank at #{settings_url}."
  end

  defp describe(accounts, settings_url) do
    {missing, current} = Enum.split_with(accounts, &gap?/1)

    cond do
      missing == [] ->
        nil

      # Most invoices are in PLN, and a rarely used foreign account must not put them all in doubt.
      Enum.any?(current, &pln?/1) and not Enum.any?(missing, &pln?/1) ->
        "Recent transfers in #{currencies(missing)} are missing in Firmowid (#{gaps(missing)}). Connected PLN " <>
          "accounts are up to date. Mention it only in an answer about #{currencies(missing)}. " <>
          where_to_check(settings_url)

      true ->
        "Recent transfers are missing in Firmowid (#{gaps(missing)}), so an invoice unpaid here may already be paid. " <>
          where_to_check(settings_url)
    end
  end

  defp where_to_check(settings_url), do: "An administrator checks the bank accounts at #{settings_url}."

  defp pln?(account), do: account.currency == "PLN"

  # One bank often has an account per currency, all with the same reason.
  defp gaps(accounts) do
    accounts
    |> Enum.group_by(&{label(&1), reason(&1)}, & &1.currency)
    |> Enum.map_join("; ", fn {{label, reason}, currencies} ->
      "#{label} #{currencies |> Enum.uniq() |> Enum.join(", ")}: #{reason}"
    end)
  end

  defp currencies(accounts), do: accounts |> Enum.map(& &1.currency) |> Enum.uniq() |> Enum.join(", ")

  # The name is typed by a person and must stay a name inside the sentence.
  defp label(account) do
    (account.name || account.institution_name || "bank")
    |> String.split()
    |> Enum.join(" ")
    |> String.slice(0, 60)
  end

  defp reason(%{latest_successful_sync_at: nil} = account),
    do: with(nil <- stopped(account), do: "the first synchronization has not finished")

  defp reason(%{latest_successful_sync_at: synced_at} = account) do
    [stopped(account), "last fetched on #{LocalDate.of(synced_at)}"]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(", ")
  end

  defp stopped(%{suspended_by_plan_at: %DateTime{}}), do: "paused by the billing plan"
  # With a working consent the schedule tries again.
  defp stopped(%{sync_stopped?: true, syncable?: true}), do: "the last synchronization failed"
  defp stopped(%{sync_stopped?: true}), do: "disconnected"
  defp stopped(_account), do: nil
end
