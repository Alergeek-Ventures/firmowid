defmodule FirmowidWeb.Guest.Utilities.Navigation do
  @moduledoc """
  Addresses of the pages for people without an account (see `FirmowidMcp.Guest`).

  A pro forma is kept nowhere: its link carries the whole of it, encrypted, and opens for
  `valid_days/0` days. Whoever has the link sees the document.
  """
  use FirmowidWeb, :verified_routes

  alias Firmowid.Invoicing.Types.GuestProForma
  alias Firmowid.Invoicing.Types.GuestProFormaItem
  alias FirmowidWeb.Core.Endpoint

  @salt "guest pro forma"
  @valid_days 30

  # A pro forma waits in a cookie while its owner signs in, and a browser keeps at most 4096 bytes of one.
  @max_token_bytes 3_500

  @doc "How many days a pro forma's link opens."
  @spec valid_days() :: pos_integer()
  def valid_days, do: @valid_days

  @doc "The token of the pro forma's address, unless the pro forma is too long for a link."
  @spec token(GuestProForma.t()) :: {:ok, String.t()} | {:error, :too_long}
  def token(%GuestProForma{} = guest) do
    data =
      guest
      |> Map.take(GuestProForma.fields())
      |> Map.update!(:items, fn items ->
        Enum.map(items, &Map.take(&1, GuestProFormaItem.fields()))
      end)

    token = Phoenix.Token.encrypt(Endpoint, @salt, data |> Jason.encode!() |> :zlib.zip())

    if byte_size(token) <= @max_token_bytes, do: {:ok, token}, else: {:error, :too_long}
  end

  # sobelow_skip ["DOS.Decompression"]
  # Only data this application encrypted itself is unpacked, and `token/1` packs a validated pro
  # forma, whose every text and number of items is limited.
  @doc "The pro forma of a token, checked again as when it was stated."
  @spec fetch(String.t() | nil) :: {:ok, GuestProForma.t()} | :error
  def fetch(token) do
    with {:ok, data} <-
           Phoenix.Token.decrypt(Endpoint, @salt, token, max_age: @valid_days * 86_400),
         {:ok, guest} <-
           Ash.Type.cast_input(GuestProForma, data |> :zlib.unzip() |> Jason.decode!()) do
      {:ok, guest}
    else
      _missing_invalid_or_expired -> :error
    end
  end

  @doc "The page of a pro forma."
  @spec pro_forma_path(String.t()) :: String.t()
  def pro_forma_path(token), do: ~p"/pro-forma-bez-konta/#{token}"

  @doc "The PDF of a pro forma."
  @spec pro_forma_pdf_path(String.t()) :: String.t()
  def pro_forma_pdf_path(token), do: ~p"/pro-forma-bez-konta/#{token}/pdf"

  @doc "Keeps the pro forma of the link for `save_path/0`."
  @spec keep_path(String.t()) :: String.t()
  def keep_path(token), do: ~p"/pro-forma-bez-konta/#{token}/zapisz"

  @doc "Where a signed-in member saves the kept pro forma. It names no pro forma, so signing in can return to it."
  @spec save_path() :: String.t()
  def save_path, do: ~p"/pro-forma-bez-konta/zapisz"

  @doc "The page that shows an e-invoice from its XML file."
  @spec e_invoice_path() :: String.t()
  def e_invoice_path, do: ~p"/e-faktura"
end
