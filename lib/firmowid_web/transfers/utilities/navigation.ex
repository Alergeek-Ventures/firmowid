defmodule FirmowidWeb.Transfers.Utilities.Navigation do
  @moduledoc """
  Paths of the transfer batches: the page of each kind.
  """

  use FirmowidWeb, :verified_routes

  alias FirmowidWeb.Transfers.Utilities.Batch

  @doc "The page of the batch; payouts belong to a month."
  @spec batch_path(Batch.kind(), Date.t() | nil) :: String.t()
  def batch_path(kind, month \\ nil)
  def batch_path(:cost_invoices, _month), do: ~p"/fakturowanie/przelewy"
  def batch_path(:payouts, nil), do: ~p"/zarzadzanie/pracownicy/przelewy"

  def batch_path(:payouts, month), do: ~p"/zarzadzanie/pracownicy/przelewy?#{[miesiac: Date.to_iso8601(month)]}"
end
