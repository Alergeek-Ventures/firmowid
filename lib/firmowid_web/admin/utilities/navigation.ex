defmodule FirmowidWeb.Admin.Utilities.Navigation do
  @moduledoc """
  Canonical navigation contract for superuser billing routes and query params.
  """

  use FirmowidWeb, :verified_routes

  alias Firmowid.Billing.PlanCatalog
  alias FirmowidWeb.Infrastructure.Utilities.QueryParams

  @list_param_keys ~w(szukaj plan tylko_nadwyzki bank ksef aktywnosc rozliczenie logowanie sortuj)
  @detail_param_keys ~w(miesiac)
  @accounts_param_keys ~w(szukaj zakres)
  @param_atom_keys %{
    "aktywnosc" => :aktywnosc,
    "bank" => :bank,
    "ksef" => :ksef,
    "logowanie" => :logowanie,
    "miesiac" => :miesiac,
    "rozliczenie" => :rozliczenie,
    "sortuj" => :sortuj,
    "plan" => :plan,
    "szukaj" => :szukaj,
    "tylko_nadwyzki" => :tylko_nadwyzki,
    "zakres" => :zakres
  }

  @doc """
  Filters query params for the organizations billing list.
  """
  @spec list_params(map()) :: map()
  def list_params(params) when is_map(params), do: take_allowed_params(params, @list_param_keys)

  @doc """
  Filters query params for the organization billing detail page.
  """
  @spec detail_params(map()) :: map()
  def detail_params(params) when is_map(params), do: take_allowed_params(params, @detail_param_keys)

  @doc """
  Filters query params for the customer accounts list.
  """
  @spec accounts_params(map()) :: map()
  def accounts_params(params) when is_map(params), do: take_allowed_params(params, @accounts_param_keys)

  @doc """
  Whether the accounts list shows every customer account, not only those without a company.
  """
  @spec parse_all_accounts?(map()) :: boolean()
  def parse_all_accounts?(params) when is_map(params), do: params["zakres"] == "wszystkie"

  @doc """
  Parses the search string from list query params.
  """
  @spec parse_search(map()) :: String.t()
  def parse_search(params) when is_map(params) do
    params |> Map.get("szukaj", "") |> to_string() |> String.trim()
  end

  @doc """
  Parses the plan filter from list query params.
  """
  @spec parse_plan(map()) :: PlanCatalog.plan() | nil
  def parse_plan(params) when is_map(params) do
    case Map.get(params, "plan") do
      nil -> nil
      "" -> nil
      raw when is_binary(raw) -> find_plan(raw)
      _ -> nil
    end
  end

  @doc """
  Parses the over-limit-only flag from list query params.
  """
  @spec parse_only_over_limit?(map()) :: boolean()
  def parse_only_over_limit?(params) when is_map(params) do
    Map.get(params, "tylko_nadwyzki") in ["1", "true", "tak"]
  end

  @steps [
    {"bank", :bank},
    {"ksef", :ksef},
    {"aktywnosc", :activity}
  ]

  @billing_stages [
    {"okres-powitalny", :welcome_period},
    {"stripe", :stripe},
    {"nadany-recznie", :granted},
    {"darmowy", :free},
    {"zablokowana", :blocked}
  ]

  @sign_in_filters [
    {"7-dni", :last_7_days},
    {"30-dni", :last_30_days},
    {"dawniej-lub-nigdy", :older_or_never}
  ]

  @sorts [{"rejestracja", :registration}, {"logowanie", :last_sign_in}]

  @doc "Returns the query params of the step filters, in the order of the steps."
  @spec step_values() :: [{String.t(), atom()}]
  def step_values, do: @steps

  @doc "Returns the URL values of the billing stage filter."
  @spec billing_stage_values() :: [{String.t(), atom()}]
  def billing_stage_values, do: @billing_stages

  @doc "Returns the URL values of the last sign-in filter."
  @spec sign_in_values() :: [{String.t(), atom()}]
  def sign_in_values, do: @sign_in_filters

  @doc "Returns the URL values of the list order."
  @spec sort_values() :: [{String.t(), atom()}]
  def sort_values, do: @sorts

  @doc """
  Parses the step filters from list query params: `true` keeps the organizations that have
  the step, `false` the ones that miss it. Steps without a filter are absent.
  """
  @spec parse_steps(map()) :: %{atom() => boolean()}
  def parse_steps(params) when is_map(params) do
    for {key, step} <- @steps,
        params[key] in ["tak", "nie"],
        into: %{},
        do: {step, params[key] == "tak"}
  end

  @doc "Moves the filter of one step on: organizations that have it, that miss it, all again."
  @spec cycle_step(map(), String.t()) :: map()
  def cycle_step(params, key) when is_map(params) and key in ["bank", "ksef", "aktywnosc"] do
    case params[key] do
      "tak" -> Map.put(params, key, "nie")
      "nie" -> Map.delete(params, key)
      _off -> Map.put(params, key, "tak")
    end
  end

  @doc "Parses the billing stage filter from list query params."
  @spec parse_billing_stage(map()) :: atom() | nil
  def parse_billing_stage(params) when is_map(params), do: find_value(@billing_stages, params["rozliczenie"])

  @doc "Parses the last sign-in filter from list query params."
  @spec parse_sign_in(map()) :: atom() | nil
  def parse_sign_in(params) when is_map(params), do: find_value(@sign_in_filters, params["logowanie"])

  @doc "Parses the list order from list query params; newest registrations first by default."
  @spec parse_sort(map()) :: :registration | :last_sign_in
  def parse_sort(params) when is_map(params), do: find_value(@sorts, params["sortuj"]) || :registration

  @doc """
  Builds the canonical billing organizations list path.
  """
  @spec settlements_path(map()) :: String.t()
  def settlements_path(params \\ %{}) when is_map(params) do
    params = list_params(params)
    ~p"/admin/rozliczenia?#{encode_params(params)}"
  end

  @doc """
  Builds the canonical organization billing detail path.
  """
  @spec settlement_path(String.t(), map()) :: String.t()
  def settlement_path(org_id, params \\ %{}) when is_binary(org_id) and is_map(params) do
    params = detail_params(params)
    ~p"/admin/rozliczenia/#{org_id}?#{encode_params(params)}"
  end

  @doc """
  Builds the path of the customer accounts list.
  """
  @spec accounts_path(map()) :: String.t()
  def accounts_path(params \\ %{}) when is_map(params) do
    ~p"/admin/konta?#{params |> accounts_params() |> encode_params()}"
  end

  @doc "Builds the path of the issues of the news email, where they are approved."
  @spec news_path() :: String.t()
  def news_path, do: ~p"/admin/nowosci"

  @doc """
  Builds the path that signs the superuser in as the organization's owner.
  """
  @spec impersonation_path(String.t()) :: String.t()
  def impersonation_path(org_id) when is_binary(org_id), do: ~p"/admin/rozliczenia/#{org_id}/impersonacja"

  defp find_value(values, raw) do
    Enum.find_value(values, fn {key, value} -> if key == raw, do: value end)
  end

  defp find_plan(raw) do
    Enum.find(PlanCatalog.plans(), &(Atom.to_string(&1) == raw))
  end

  defp encode_params(params) do
    params
    |> Map.new(fn
      {key, %Date{} = value} -> {key, value |> Date.beginning_of_month() |> Date.to_iso8601()}
      {key, value} -> {key, value}
    end)
    |> QueryParams.compact()
  end

  defp take_allowed_params(params, allowed_keys) do
    QueryParams.take_allowed_params(params, allowed_keys, @param_atom_keys)
  end
end
