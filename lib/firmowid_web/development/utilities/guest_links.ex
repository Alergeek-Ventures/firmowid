defmodule FirmowidWeb.Development.Utilities.GuestLinks do
  @moduledoc """
  Addresses of the pages for people without an account (`FirmowidMcp.Guest`).

  A pro forma is kept nowhere: its link carries the whole of it, encrypted, and opens for
  `valid_days/0` days. Whoever has the link sees the document.

  The addresses are plain strings, since `~p` warns about routes that exist only in development.
  """
  alias Firmowid.Invoicing.Types.GuestProForma
  alias Firmowid.Invoicing.Types.GuestProFormaItem
  alias FirmowidWeb.Core.Endpoint

  @salt "guest pro forma"
  @valid_days 30

  @doc "How many days a pro forma's link opens."
  @spec valid_days() :: pos_integer()
  def valid_days, do: @valid_days

  @doc "The token of the pro forma's address."
  @spec token(Ash.Resource.record()) :: String.t()
  def token(%GuestProForma{} = guest) do
    data =
      guest
      |> Map.take(GuestProForma.fields())
      |> Map.update!(:items, fn items ->
        Enum.map(items, &Map.take(&1, GuestProFormaItem.fields()))
      end)

    Phoenix.Token.encrypt(Endpoint, @salt, data |> Jason.encode!() |> :zlib.zip())
  end

  @doc "The pro forma of a token, checked again as when it was stated."
  @spec fetch(String.t()) :: {:ok, Ash.Resource.record()} | :error
  def fetch(token) do
    with {:ok, data} <-
           Phoenix.Token.decrypt(Endpoint, @salt, token, max_age: @valid_days * 86_400),
         {:ok, guest} <-
           GuestProForma
           |> Ash.Changeset.for_create(:create, data |> :zlib.unzip() |> Jason.decode!())
           |> Ash.Changeset.apply_attributes() do
      {:ok, guest}
    else
      _invalid_or_expired -> :error
    end
  end

  @doc "The page of a pro forma."
  @spec pro_forma_path(String.t()) :: String.t()
  def pro_forma_path(token), do: "/development/pro-forma/#{token}"

  @doc "The page that shows an e-invoice from its XML file."
  @spec e_invoice_path() :: String.t()
  def e_invoice_path, do: "/development/e-faktura"
end
