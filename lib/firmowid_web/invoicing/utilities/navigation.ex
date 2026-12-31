defmodule FirmowidWeb.Invoicing.Utilities.Navigation do
  @moduledoc """
  Central navigation contract for invoicing return paths.
  """

  use FirmowidWeb, :verified_routes

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias FirmowidWeb.Infrastructure.Utilities.Navigation, as: InfrastructureNavigation
  alias FirmowidWeb.Infrastructure.Utilities.QueryParams
  alias FirmowidWeb.Invoicing.SalesInvoices.Utilities.CreatorQueryParams
  alias FirmowidWeb.Invoicing.Utilities.InvoiceDownloadParams
  alias FirmowidWeb.Invoicing.Utilities.QueryCodec

  @type invoicing_index_target :: %{
          required(:month) => Date.t(),
          required(:filter) => QueryCodec.filter(),
          required(:subfilter) => QueryCodec.subfilter() | nil,
          optional(:search) => String.t()
        }
  @type return_target ::
          {:invoicing_index, invoicing_index_target()}
          | {:transaction_show, Ash.UUID.t(), return_destination()}
  @type return_destination :: return_target() | String.t() | nil

  @doc """
  Builds the canonical path of the list of invoices or of transactions for the given params.
  """
  @spec invoicing_index_path(invoicing_index_target()) :: String.t()
  def invoicing_index_path(%{month: month, filter: filter, subfilter: subfilter} = target) do
    query =
      QueryParams.compact(
        miesiac: month |> Date.beginning_of_month() |> Date.to_iso8601(),
        filtr: QueryCodec.encode_filter(filter),
        podfiltr: encode_subfilter(subfilter),
        szukaj: target[:search]
      )

    ~p"/fakturowanie?#{query}"
  end

  @doc """
  Builds the path of the list of invoices of every month.
  """
  @spec invoices_list_path() :: String.t()
  def invoices_list_path, do: ~p"/fakturowanie?#{[filtr: QueryCodec.encode_filter(:invoices)]}"

  @doc """
  Builds the path of the list of transactions of every month.
  """
  @spec transactions_list_path() :: String.t()
  def transactions_list_path, do: ~p"/fakturowanie?#{[filtr: QueryCodec.encode_filter(:transactions)]}"

  @doc """
  Builds the canonical sales invoice creator path.
  """
  @spec sales_invoice_creator_path() :: String.t()
  def sales_invoice_creator_path, do: ~p"/sprzedazowe"

  @spec sales_invoice_creator_path(map()) :: String.t()
  def sales_invoice_creator_path(params) when is_map(params) do
    ~p"/sprzedazowe?#{QueryParams.compact(params)}"
  end

  @doc "Builds the path of the creator opened to issue a pro forma."
  @spec pro_forma_creator_path() :: String.t()
  def pro_forma_creator_path, do: sales_invoice_creator_path(%{rodzaj: "pro-forma"})

  @doc """
  Resolves a raw sales-invoice creator return path into its canonical allowlisted path.
  """
  @spec sales_invoice_creator_return_path(String.t() | nil) :: String.t() | nil
  def sales_invoice_creator_return_path(nil), do: nil

  def sales_invoice_creator_return_path(raw_return_to) when is_binary(raw_return_to) do
    case URI.parse(raw_return_to) do
      %URI{
        scheme: nil,
        host: nil,
        authority: nil,
        fragment: nil,
        path: "/sprzedazowe",
        query: query
      } ->
        params = URI.decode_query(query || "")

        case CreatorQueryParams.normalize_return_params(params) do
          {:ok, normalized_params} -> sales_invoice_creator_path(Map.new(normalized_params))
          _other -> nil
        end

      _other ->
        nil
    end
  end

  def sales_invoice_creator_return_path(_raw_return_to), do: nil

  @doc """
  Builds the monthly invoice-download path.
  """
  @spec month_download_path(Date.t(), map()) :: String.t()
  def month_download_path(%Date{} = month, options) when is_map(options) do
    ~p"/pobierz-miesiac" <>
      "?" <> InvoiceDownloadParams.encode_month_download_query(month, options)
  end

  @doc """
  Builds a PDF download path with the internal-note query param.
  """
  @spec pdf_download_path(String.t(), boolean()) :: String.t()
  def pdf_download_path(path, include_internal_note) when is_binary(path) and is_boolean(include_internal_note) do
    path <> "?" <> InvoiceDownloadParams.encode_pdf_query(include_internal_note)
  end

  @doc """
  Builds the canonical sales-invoice PDF download path.
  """
  @spec sales_invoice_pdf_path(SalesInvoice.t() | Ash.UUID.t()) :: String.t()
  def sales_invoice_pdf_path(invoice_or_id)

  def sales_invoice_pdf_path(%SalesInvoice{id: id}), do: sales_invoice_pdf_path(id)

  def sales_invoice_pdf_path(id) when is_binary(id) do
    ~p"/sprzedazowe/#{id}/pobierz"
  end

  @doc "Builds the path a sales invoice's e-invoice file (XML) is downloaded from."
  @spec sales_invoice_e_invoice_path(SalesInvoice.t()) :: String.t()
  def sales_invoice_e_invoice_path(%SalesInvoice{id: id}), do: ~p"/sprzedazowe/#{id}/e-faktura"

  @doc "Builds the path the document KSeF holds for an invoice (XML) is downloaded from."
  @spec ksef_xml_path(SalesInvoice.t() | CostInvoice.t()) :: String.t()
  def ksef_xml_path(%SalesInvoice{id: id}), do: ~p"/sprzedazowe/#{id}/xml-z-ksef"
  def ksef_xml_path(%CostInvoice{id: id}), do: ~p"/kosztowe/#{id}/xml-z-ksef"

  @doc "Builds the path the UPO of a sales invoice (XML) is downloaded from."
  @spec sales_invoice_upo_path(SalesInvoice.t()) :: String.t()
  def sales_invoice_upo_path(%SalesInvoice{id: id}), do: ~p"/sprzedazowe/#{id}/upo"

  @doc "Builds the sales-invoice PDF preview path."
  @spec sales_invoice_pdf_preview_path(Ash.UUID.t()) :: String.t()
  def sales_invoice_pdf_preview_path(id), do: ~p"/sprzedazowe/#{id}/pdf"

  @doc """
  Builds the canonical sales-invoice PDF download path with query params.
  """
  @spec sales_invoice_pdf_download_path(SalesInvoice.t() | Ash.UUID.t(), boolean()) :: String.t()
  def sales_invoice_pdf_download_path(invoice_or_id, include_internal_note)

  def sales_invoice_pdf_download_path(%SalesInvoice{id: id}, include_internal_note),
    do: sales_invoice_pdf_download_path(id, include_internal_note)

  def sales_invoice_pdf_download_path(id, include_internal_note) when is_binary(id) do
    pdf_download_path(sales_invoice_pdf_path(id), include_internal_note)
  end

  @doc "Builds the path of a pro forma's page with an optional return destination."
  @spec pro_forma_show_path(ProFormaInvoice.t(), return_destination()) :: String.t()
  def pro_forma_show_path(%ProFormaInvoice{id: id}, return_to \\ nil),
    do: append_return_to(~p"/pro-forma/#{id}", normalize_return_to(return_to))

  @doc "Builds the path of an expected invoice's page with an optional return destination."
  @spec expected_invoice_show_path(ExpectedInvoice.t(), return_destination()) :: String.t()
  def expected_invoice_show_path(%ExpectedInvoice{id: id}, return_to \\ nil),
    do: append_return_to(~p"/prognozy-faktur/#{id}", normalize_return_to(return_to))

  @doc "Builds the path an expected invoice is changed on."
  @spec expected_invoice_edit_path(ExpectedInvoice.t()) :: String.t()
  def expected_invoice_edit_path(%ExpectedInvoice{id: id}), do: ~p"/prognozy-faktur/#{id}/edytuj"

  @doc "Builds the path of a recurring invoice's settings."
  @spec recurring_invoice_path(Ash.UUID.t()) :: String.t()
  def recurring_invoice_path(id), do: ~p"/faktury-cykliczne/#{id}"

  @doc "Builds the path a pro forma's PDF is downloaded from."
  @spec pro_forma_pdf_path(ProFormaInvoice.t()) :: String.t()
  def pro_forma_pdf_path(%ProFormaInvoice{id: id}), do: ~p"/pro-forma/#{id}/pobierz"

  @doc """
  Builds the canonical cost-invoice PDF download path.
  """
  @spec cost_invoice_pdf_path(CostInvoice.t() | Ash.UUID.t()) :: String.t()
  def cost_invoice_pdf_path(invoice_or_id)

  def cost_invoice_pdf_path(%CostInvoice{id: id}), do: cost_invoice_pdf_path(id)

  def cost_invoice_pdf_path(id) when is_binary(id) do
    ~p"/kosztowe/#{id}/pobierz"
  end

  @doc "Builds the single-document PDF preview path."
  @spec cost_invoice_pdf_preview_path(CostInvoice.t() | Ash.UUID.t()) :: String.t()
  def cost_invoice_pdf_preview_path(%CostInvoice{id: id}), do: cost_invoice_pdf_preview_path(id)
  def cost_invoice_pdf_preview_path(id), do: ~p"/kosztowe/#{id}/pdf"

  @doc "Builds the invoice-family ZIP download path."
  @spec cost_invoice_archive_path(CostInvoice.t() | Ash.UUID.t()) :: String.t()
  def cost_invoice_archive_path(%CostInvoice{id: id}), do: cost_invoice_archive_path(id)
  def cost_invoice_archive_path(id), do: ~p"/kosztowe/#{id}/pobierz-zestaw"

  @doc """
  Builds the canonical cost-invoice PDF download path with query params.
  """
  @spec cost_invoice_pdf_download_path(CostInvoice.t() | Ash.UUID.t(), boolean()) :: String.t()
  def cost_invoice_pdf_download_path(invoice_or_id, include_internal_note)

  def cost_invoice_pdf_download_path(%CostInvoice{id: id}, include_internal_note),
    do: cost_invoice_pdf_download_path(id, include_internal_note)

  def cost_invoice_pdf_download_path(id, include_internal_note) when is_binary(id) do
    pdf_download_path(cost_invoice_pdf_path(id), include_internal_note)
  end

  @doc """
  Parses raw invoicing index query params into the canonical typed state. Without a
  list asked for in `filtr`, the filter is `nil`.
  """
  @spec parse_invoicing_index_params(map(), Date.t()) :: %{
          required(:month) => Date.t(),
          required(:filter) => QueryCodec.filter() | nil,
          required(:subfilter) => QueryCodec.subfilter() | nil,
          optional(:search) => String.t()
        }
  def parse_invoicing_index_params(params, date \\ Date.utc_today()) when is_map(params) do
    put_search(
      %{
        month: QueryParams.parse_date(params, "miesiac", Date.beginning_of_month(date)),
        filter: QueryCodec.parse_filter(Map.get(params, "filtr")),
        subfilter: QueryCodec.parse_subfilter(Map.get(params, "podfiltr"))
      },
      params
    )
  end

  # The phrase the list is narrowed to, kept only when there is one.
  defp put_search(target, %{"szukaj" => search}) when is_binary(search) and search != "",
    do: Map.put(target, :search, search)

  defp put_search(target, _params), do: target

  @doc """
  Builds the canonical transaction details path with an optional return destination.
  """
  @spec transaction_show_path(Transaction.t() | Ash.UUID.t(), return_destination()) :: String.t()
  def transaction_show_path(transaction_or_id, return_to \\ nil)

  def transaction_show_path(%Transaction{id: id}, return_to), do: transaction_show_path(id, return_to)

  def transaction_show_path(id, return_to) when is_binary(id),
    do: append_return_to(~p"/transakcje/#{id}", normalize_return_to(return_to))

  @doc """
  Builds the canonical sales invoice details path with an optional return destination.
  """
  @spec sales_invoice_show_path(SalesInvoice.t() | Ash.UUID.t(), return_destination()) ::
          String.t()
  def sales_invoice_show_path(invoice_or_id, return_to \\ nil)

  def sales_invoice_show_path(%SalesInvoice{id: id}, return_to), do: sales_invoice_show_path(id, return_to)

  def sales_invoice_show_path(id, return_to) when is_binary(id),
    do: append_return_to(~p"/sprzedazowe/#{id}", normalize_return_to(return_to))

  @doc """
  Builds the path of the invoice page that cancels the invoice and opens the creator with a copy
  of it, to fix what a correction must not change.
  """
  @spec sales_invoice_cancel_and_reissue_path(
          SalesInvoice.t() | Ash.UUID.t(),
          return_destination()
        ) :: String.t()
  def sales_invoice_cancel_and_reissue_path(invoice_or_id, return_to \\ nil)

  def sales_invoice_cancel_and_reissue_path(%SalesInvoice{id: id}, return_to),
    do: sales_invoice_cancel_and_reissue_path(id, return_to)

  def sales_invoice_cancel_and_reissue_path(id, return_to) when is_binary(id) do
    query =
      QueryParams.compact(
        akcja: "anuluj-i-wystaw-nowa",
        powrot_do: normalize_return_to(return_to)
      )

    ~p"/sprzedazowe/#{id}?#{query}"
  end

  @doc """
  Reads the action the invoice page opens for: cancelling the invoice and issuing a new one.
  """
  @spec sales_invoice_show_action(map()) :: :cancel_and_reissue | nil
  def sales_invoice_show_action(%{"akcja" => "anuluj-i-wystaw-nowa"}), do: :cancel_and_reissue
  def sales_invoice_show_action(_params), do: nil

  @doc """
  Builds the canonical sales invoice edit path with an optional return destination.
  """
  @spec sales_invoice_edit_path(SalesInvoice.t() | Ash.UUID.t(), return_destination()) ::
          String.t()
  def sales_invoice_edit_path(invoice_or_id, return_to \\ nil)

  def sales_invoice_edit_path(%SalesInvoice{id: id}, return_to), do: sales_invoice_edit_path(id, return_to)

  def sales_invoice_edit_path(id, return_to) when is_binary(id),
    do: append_return_to(~p"/sprzedazowe/#{id}/edytuj", normalize_return_to(return_to))

  @doc """
  Builds the canonical sales invoice summary path with an optional return destination.
  """
  @spec sales_invoice_summary_path(SalesInvoice.t() | Ash.UUID.t(), return_destination()) ::
          String.t()
  def sales_invoice_summary_path(invoice_or_id, return_to \\ nil)

  def sales_invoice_summary_path(%SalesInvoice{id: id}, return_to), do: sales_invoice_summary_path(id, return_to)

  def sales_invoice_summary_path(id, return_to) when is_binary(id),
    do: append_return_to(~p"/sprzedazowe/#{id}/podsumowanie", normalize_return_to(return_to))

  @doc """
  Builds the canonical cost invoice details path with an optional return destination.
  """
  @spec cost_invoice_show_path(CostInvoice.t() | Ash.UUID.t(), return_destination()) ::
          String.t()
  def cost_invoice_show_path(invoice_or_id, return_to \\ nil)

  def cost_invoice_show_path(%CostInvoice{id: id}, return_to), do: cost_invoice_show_path(id, return_to)

  def cost_invoice_show_path(id, return_to) when is_binary(id),
    do: append_return_to(~p"/kosztowe/#{id}", normalize_return_to(return_to))

  @doc """
  Builds the path of the page of a corrected invoice that opens on one of its documents: the
  invoice as it was issued, or a correction.
  """
  @spec invoice_document_path(
          SalesInvoice.t() | CostInvoice.t(),
          Ash.UUID.t(),
          return_destination()
        ) ::
          String.t()
  def invoice_document_path(invoice, document_id, return_to \\ nil)

  def invoice_document_path(%SalesInvoice{id: id}, document_id, return_to),
    do: ~p"/sprzedazowe/#{id}?#{document_query(document_id, return_to)}"

  def invoice_document_path(%CostInvoice{id: id}, document_id, return_to),
    do: ~p"/kosztowe/#{id}?#{document_query(document_id, return_to)}"

  defp document_query(document_id, return_to),
    do: QueryParams.compact(dokument: document_id, powrot_do: normalize_return_to(return_to))

  @doc """
  Reads the document the invoice page opens on, if any (see `invoice_document_path/3`).
  """
  @spec invoice_document_id(map()) :: String.t() | nil
  def invoice_document_id(%{"dokument" => id}) when is_binary(id), do: id
  def invoice_document_id(_params), do: nil

  @doc """
  Parses a raw `return_to` query param into a typed, allowlisted target.
  """
  @spec parse_return_target(String.t() | nil) :: return_target() | nil
  def parse_return_target(nil), do: nil

  def parse_return_target(raw_return_to) when is_binary(raw_return_to) do
    case URI.parse(raw_return_to) do
      %URI{scheme: nil, host: nil, authority: nil, fragment: nil, path: path, query: query} ->
        path
        |> resolve_allowlisted_target(query)
        |> case do
          {:ok, target} -> target
          :error -> nil
        end

      _ ->
        nil
    end
  end

  def parse_return_target(_raw_return_to), do: nil

  @doc """
  Renders a typed return target back into its canonical path.
  """
  @spec return_target_path(return_target() | nil) :: String.t() | nil
  def return_target_path(nil), do: nil

  def return_target_path({:invoicing_index, params}), do: invoicing_index_path(params)

  def return_target_path({:transaction_show, transaction_id, nested_return_target}) do
    append_return_to(
      ~p"/transakcje/#{transaction_id}",
      normalize_return_to(nested_return_target)
    )
  end

  @doc """
  Resolves a raw `return_to` query param into a canonical, allowlisted path.
  """
  @spec return_to_path(return_destination()) :: String.t() | nil
  def return_to_path(nil), do: nil

  def return_to_path({:invoicing_index, _params} = target), do: return_target_path(target)

  def return_to_path({:transaction_show, _transaction_id, _nested_target} = target), do: return_target_path(target)

  def return_to_path(raw_return_to) when is_binary(raw_return_to) do
    case parse_return_target(raw_return_to) do
      nil -> InfrastructureNavigation.allowlisted_return_path(raw_return_to)
      return_target -> return_target_path(return_target)
    end
  end

  def return_to_path(_raw_return_to), do: nil

  defp resolve_allowlisted_target("/fakturowanie", query), do: resolve_invoicing_index_target(query)

  defp resolve_allowlisted_target(path, query), do: resolve_transaction_show_target(path, query)

  defp resolve_invoicing_index_target(query) do
    params = URI.decode_query(query || "")

    with true <- Enum.all?(Map.keys(params), &(&1 in QueryCodec.invoicing_index_param_keys())),
         {:ok, month} <- parse_month(params),
         {:ok, filter} <- parse_filter(params),
         {:ok, subfilter} <- parse_subfilter(params) do
      {:ok, {:invoicing_index, put_search(%{month: month, filter: filter, subfilter: subfilter}, params)}}
    else
      _ -> :error
    end
  end

  defp resolve_transaction_show_target(path, query) do
    with {:ok, transaction_id} <- parse_transaction_path(path),
         {:ok, return_target} <- parse_nested_return_target(query) do
      {:ok, {:transaction_show, transaction_id, return_target}}
    else
      _ -> :error
    end
  end

  defp parse_transaction_path("/transakcje/" <> transaction_id) do
    if transaction_id != "" and not String.contains?(transaction_id, "/") do
      {:ok, transaction_id}
    else
      :error
    end
  end

  defp parse_transaction_path(_path), do: :error

  defp parse_nested_return_target(nil), do: {:ok, nil}

  defp parse_nested_return_target(query) do
    case URI.decode_query(query) do
      %{} = params when map_size(params) == 0 ->
        {:ok, nil}

      %{"powrot_do" => raw_return_to} ->
        case parse_return_target(raw_return_to) do
          nil ->
            case InfrastructureNavigation.allowlisted_return_path(raw_return_to) do
              nil -> :error
              return_to -> {:ok, return_to}
            end

          return_target ->
            {:ok, return_target}
        end

      _ ->
        :error
    end
  end

  defp parse_month(%{"miesiac" => month}) do
    case Date.from_iso8601(month) do
      {:ok, parsed_month} -> {:ok, parsed_month}
      _ -> :error
    end
  end

  defp parse_month(_params), do: :error

  defp parse_filter(%{"filtr" => raw_filter}) do
    case QueryCodec.parse_filter(raw_filter) do
      nil -> :error
      filter -> {:ok, filter}
    end
  end

  defp parse_filter(_params), do: :error

  defp parse_subfilter(%{"podfiltr" => raw_subfilter}) do
    case QueryCodec.parse_subfilter(raw_subfilter) do
      nil -> :error
      subfilter -> {:ok, subfilter}
    end
  end

  defp parse_subfilter(_params), do: {:ok, nil}

  defp append_return_to(path, return_to) when is_binary(return_to) and return_to != "" do
    path <> "?" <> URI.encode_query(%{powrot_do: return_to})
  end

  defp append_return_to(path, _return_to), do: path

  defp normalize_return_to(return_to) when is_binary(return_to), do: return_to_path(return_to)
  defp normalize_return_to(return_to), do: return_target_path(return_to)

  defp encode_subfilter(nil), do: nil
  defp encode_subfilter(subfilter), do: QueryCodec.encode_subfilter(subfilter)
end
