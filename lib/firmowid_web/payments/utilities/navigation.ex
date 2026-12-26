defmodule FirmowidWeb.Payments.Utilities.Navigation do
  @moduledoc "Paths of the payment file: for cost invoices, and for a month's payouts."

  use FirmowidWeb, :verified_routes

  @doc "Builds the path of the payment file for cost invoices."
  @spec invoices_path() :: String.t()
  def invoices_path, do: ~p"/fakturowanie/przelewy"

  @doc "Builds the path of the payment file for the month's payouts."
  @spec payouts_path(Date.t()) :: String.t()
  def payouts_path(%Date{} = month), do: ~p"/zarzadzanie/pracownicy/przelewy?#{[miesiac: Date.to_iso8601(month)]}"
end
