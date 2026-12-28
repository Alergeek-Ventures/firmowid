defmodule FirmowidWeb.Invoicing.Utilities.QueryCodec do
  @moduledoc """
  Canonical codec for user-facing invoicing query values.
  """

  alias FirmowidWeb.Infrastructure.Utilities.PolishValues

  @filter_values %{
    "faktury" => :invoices,
    "transakcje" => :transactions
  }
  @filter_params Map.new(@filter_values, fn {key, value} -> {value, key} end)

  @subfilter_values %{
    "sprzedazowe" => :sprzedazowe,
    "zakupowe" => :zakupowe,
    "niedopasowane" => :niedopasowane,
    "wplywy" => :wplywy,
    "wydatki" => :wydatki
  }
  @subfilter_params Map.new(@subfilter_values, fn {key, value} -> {value, key} end)

  @invoicing_index_param_keys ~w(miesiac filtr podfiltr szukaj)

  @type filter :: :invoices | :transactions
  @type subfilter :: :sprzedazowe | :zakupowe | :niedopasowane | :wplywy | :wydatki
  @type invoice_language :: :pl | :en

  @doc """
  Returns the allowlisted user-facing param keys for the invoicing index route.
  """
  @spec invoicing_index_param_keys() :: [String.t()]
  def invoicing_index_param_keys, do: @invoicing_index_param_keys

  @doc """
  Parses the invoicing filter query value.
  """
  @spec parse_filter(String.t() | nil) :: filter() | nil
  def parse_filter(raw_value), do: PolishValues.parse_atom(raw_value, @filter_values)

  @doc """
  Encodes the invoicing filter query value.
  """
  @spec encode_filter(filter()) :: String.t()
  def encode_filter(filter), do: PolishValues.encode_atom(filter, @filter_params)

  @doc """
  Parses the invoicing subfilter query value.
  """
  @spec parse_subfilter(String.t() | nil) :: subfilter() | nil
  def parse_subfilter(raw_value), do: PolishValues.parse_atom(raw_value, @subfilter_values)

  @doc """
  Encodes the invoicing subfilter query value.
  """
  @spec encode_subfilter(subfilter()) :: String.t()
  def encode_subfilter(subfilter), do: PolishValues.encode_atom(subfilter, @subfilter_params)

  @doc """
  Parses the public invoice language query value.
  """
  @spec parse_invoice_language(String.t() | nil) :: invoice_language() | nil
  def parse_invoice_language(raw_value), do: PolishValues.parse_language(raw_value)

  @doc """
  Encodes the public invoice language query value.
  """
  @spec encode_invoice_language(invoice_language()) :: String.t()
  def encode_invoice_language(language), do: PolishValues.encode_language(language)
end
