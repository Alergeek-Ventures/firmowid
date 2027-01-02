defmodule FirmowidWeb.Organization.Utilities.BankPicker do
  @moduledoc """
  Which banks a bank picker shows, in registration and in a company's first steps, and how the two
  entries of one bank differ.
  """
  alias Firmowid.Finances.Institution

  # How the GoCardless IDs of the banks most Polish companies use start, in the order they show.
  # A bank keeps its ID when it changes its name, as Santander did when it became Erste.
  # GoCardless's mock bank, listed only in development, leads them.
  @popular_ids [
    "SANDBOXFINANCE_",
    "PKO_",
    "MBANK_",
    "ING_",
    "SANTANDER_",
    "PEKAO_",
    "BANK_MILLENNIUM_",
    "ALIOR_"
  ]
  @shown 10

  # The banks GoCardless lists twice: the bank's other entry, and where this one's customers log in, in
  # the bank's own words. The split is not private against company accounts: small companies mostly
  # use the first service. The names come from the login menus of erste.pl, mbank.pl, bnpparibas.pl and
  # pkobp.pl, and each entry was followed to its login page on 2 January 2027. Both entries of Erste
  # open one page, where a button leads to iBiznes24. Both of Nest Bank open the same login, so
  # nothing but GoCardless's names tells them apart.
  @listed_twice %{
    "PKO_BPKOPLPW" => {"PKO_BUSINESS_BPKOPLPW", "iPKO"},
    "PKO_BUSINESS_BPKOPLPW" => {"PKO_BPKOPLPW", "iPKO biznes"},
    "MBANK_RETAIL_BREXPLPW" => {"MBANK_CORPORATE_BREXPLPW", "online.mbank.pl"},
    "MBANK_CORPORATE_BREXPLPW" => {"MBANK_RETAIL_BREXPLPW", "mBank CompanyNet"},
    "SANTANDER_PL_WBKPPLPP" => {"SANTANDER_PL_CORP_WBKPPLPP", "Erste online, Mini Firma, Moja Firma Plus"},
    "SANTANDER_PL_CORP_WBKPPLPP" => {"SANTANDER_PL_WBKPPLPP", "iBiznes24"},
    "BNP_PL_PPABPLPK" => {"BNP_PL_CORPORATE_PPABPLPK", "GOonline"},
    "BNP_PL_CORPORATE_PPABPLPK" => {"BNP_PL_PPABPLPK", "GOonline Biznes"},
    "NEST_BANK_NESBPLPW" => {"NEST_BANK_CORPORATE_NESBPLPW", nil},
    "NEST_BANK_CORPORATE_NESBPLPW" => {"NEST_BANK_NESBPLPW", nil}
  }

  @doc """
  The first banks whose name or ID contains `query`, the popular ones before the rest, which keep
  GoCardless's order. The ID finds a bank by the name it had before.
  """
  @spec visible([Institution.t()], String.t()) :: [
          Institution.t()
        ]
  def visible(institutions, query) do
    query = query |> String.trim() |> String.downcase()

    institutions
    |> Enum.filter(&(matches?(&1.name, query) or matches?(&1.id, query)))
    |> Enum.sort_by(&popularity(&1.id))
    |> Enum.take(@shown)
  end

  @doc "Where the customers of this entry log in, when the bank is listed twice and the entries differ in it."
  @spec login_service(String.t()) :: String.t() | nil
  def login_service(institution_id) do
    {_other_id, service} = Map.get(@listed_twice, institution_id, {nil, nil})
    service
  end

  @doc "The other entry of the bank `institution_id` names, when the bank is listed twice."
  @spec other_entry([Institution.t()], String.t() | nil) :: Institution.t() | nil
  def other_entry(institutions, institution_id) do
    {other_id, _service} = Map.get(@listed_twice, institution_id, {nil, nil})
    Enum.find(institutions, &(&1.id == other_id))
  end

  defp matches?(text, query), do: text |> String.downcase() |> String.contains?(query)

  defp popularity(id), do: Enum.find_index(@popular_ids, &String.starts_with?(id, &1)) || length(@popular_ids)
end
