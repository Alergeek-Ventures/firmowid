defmodule FirmowidWeb.Inventory.Utilities.Navigation do
  @moduledoc "URL contract of the equipment inventory: the list with its filters and the pages of each equipment."

  use FirmowidWeb, :verified_routes

  alias FirmowidWeb.Infrastructure.Utilities.PolishValues

  @status_values %{"dostepne" => :available, "wydane" => :issued, "zlikwidowane" => :liquidated}
  @status_params %{available: "dostepne", issued: "wydane", liquidated: "zlikwidowane"}

  @sort_values %{
    "nazwa" => :name,
    "kategoria" => :kind,
    "numer_seryjny" => :serial_number,
    "status" => :status,
    "osoba" => :holder,
    "data_wydania" => :issued_on,
    "data_likwidacji" => :liquidated_on
  }
  @sort_params Map.new(@sort_values, fn {key, value} -> {value, key} end)
  @default_sort {:name, :asc}

  @kind_values %{
    "laptop" => :laptop,
    "telefon" => :phone,
    "monitor" => :monitor,
    "inne" => :other
  }
  @kind_params Map.new(@kind_values, fn {key, value} -> {value, key} end)
  # The order in which the address lists the selected kinds.
  @kinds [:laptop, :phone, :monitor, :other]

  @type status :: :available | :issued | :liquidated | nil
  @type kind :: :laptop | :phone | :monitor | :other
  @type sort ::
          {:name | :kind | :serial_number | :status | :holder | :issued_on | :liquidated_on, :asc | :desc}

  @doc """
  The equipment list, all equipment in use by name from A to Z unless narrowed:

    * `:status` to the available, the issued or the liquidated equipment,
    * `:kinds` to some categories,
    * `:search` to a phrase,
    * `:sort` orders it by another column.
  """
  @spec list_path([
          {:status, status()} | {:kinds, [kind()]} | {:search, String.t()} | {:sort, sort()}
        ]) ::
          String.t()
  def list_path(opts \\ []) do
    search = opts[:search]
    kinds = Keyword.get(opts, :kinds, [])

    sort_query =
      case Keyword.get(opts, :sort, @default_sort) do
        @default_sort ->
          []

        {column, order} ->
          [sortuj: @sort_params[column], kolejnosc: PolishValues.encode_sort_order(order)]
      end

    query =
      [
        filtr: @status_params[opts[:status]],
        kategoria:
          if(kinds != [],
            do: @kinds |> Enum.filter(&(&1 in kinds)) |> Enum.map_join(",", &@kind_params[&1])
          ),
        szukaj: if(search != "", do: search)
      ] ++ sort_query

    case Enum.reject(query, &is_nil(elem(&1, 1))) do
      [] -> ~p"/zarzadzanie/sprzet"
      query -> ~p"/zarzadzanie/sprzet?#{query}"
    end
  end

  @doc "Parses the `filtr` query value of the equipment list."
  @spec parse_status(map()) :: status()
  def parse_status(params), do: PolishValues.parse_atom(params["filtr"], @status_values)

  @doc "Parses the `kategoria` query value of the equipment list: categories separated by commas."
  @spec parse_kinds(map()) :: [kind()]
  def parse_kinds(%{"kategoria" => value}) when is_binary(value) do
    value
    |> String.split(",")
    |> Enum.map(&PolishValues.parse_atom(&1, @kind_values))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  def parse_kinds(_params), do: []

  @doc "Parses the `szukaj` query value of the equipment list."
  @spec parse_search(map()) :: String.t()
  def parse_search(params), do: String.trim(params["szukaj"] || "")

  @doc "Parses the `sortuj` and `kolejnosc` query values of the equipment list."
  @spec parse_sort(map()) :: sort()
  def parse_sort(params) do
    case PolishValues.parse_atom(params["sortuj"], @sort_values) do
      nil -> @default_sort
      column -> {column, PolishValues.parse_sort_order(params["kolejnosc"]) || :asc}
    end
  end

  @doc "The page that adds equipment."
  @spec new_path() :: String.t()
  def new_path, do: ~p"/zarzadzanie/sprzet/dodaj"

  @doc "The page of one equipment with its history."
  @spec equipment_path(String.t()) :: String.t()
  def equipment_path(id), do: ~p"/zarzadzanie/sprzet/#{id}"

  @doc "The page that edits one equipment."
  @spec edit_path(String.t()) :: String.t()
  def edit_path(id), do: ~p"/zarzadzanie/sprzet/#{id}/edycja"
end
