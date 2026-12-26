defmodule FirmowidMcp.BankData do
  @moduledoc """
  Adds a sentence about missing bank data to the MCP answers it changes the meaning of: transfers,
  suggested payments, unpaid and missing invoices, and what to pay. Banks are connected only in the
  Firmowid web app.

  `list_tax_payments` is left out: its own answer names the accounts with a gap, by the same rule.
  """

  alias Firmowid.Finances.BankDataGap
  alias Firmowid.Scope
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation

  @payment_tools ~w(list_transactions suggest_sales_invoice_transactions suggest_cost_invoice_transactions
                    list_payment_proposals list_inbox_overdue_costs list_missing_invoices list_payables
                    calculate_late_payment_interest)
  @invoice_tools ~w(list_sales_invoices list_cost_invoices)

  @doc """
  Appends the sentence as its own content block, because an answer that is a list has no place for
  another key. An answer that is an object also gets it as `bank_data_notice`: some clients show
  the model only the structured content. Every other result passes unchanged.
  """
  @spec result(map(), map(), Plug.Conn.t()) :: map()
  def result(%{"content" => content} = result, request, conn) do
    with true <- about_payments?(request),
         notice when is_binary(notice) <- notice(conn) do
      result = %{result | "content" => content ++ [%{"type" => "text", "text" => notice}]}

      case result do
        %{"structuredContent" => %{} = structured} ->
          %{result | "structuredContent" => Map.put(structured, "bank_data_notice", notice)}

        # Structured lists, of the newest protocol only, repeat the content and would hide the sentence.
        _list ->
          Map.delete(result, "structuredContent")
      end
    else
      _nothing_to_say -> result
    end
  end

  def result(result, _request, _conn), do: result

  defp about_payments?(%{"method" => "tools/call", "params" => %{"name" => name} = params}) do
    name in @payment_tools or (name in @invoice_tools and unpaid?(params["arguments"]))
  end

  defp about_payments?(_request), do: false

  defp unpaid?(%{"input" => %{"overdue_on" => overdue_on}}) when is_binary(overdue_on), do: true
  defp unpaid?(%{"input" => %{"reconciliation" => "pending"}}), do: true
  defp unpaid?(_arguments), do: false

  defp notice(conn) do
    BankDataGap.notice(
      FirmowidMcp.endpoint().url() <> SettingsNavigation.canonical_path(:bank_accounts),
      %Scope{actor: Ash.PlugHelpers.get_actor(conn), tenant: Ash.PlugHelpers.get_tenant(conn)}
    )
  end
end
