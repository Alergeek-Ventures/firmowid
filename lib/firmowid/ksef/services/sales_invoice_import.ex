defmodule Firmowid.Ksef.Services.SalesInvoiceImport do
  @moduledoc """
  Records sales invoices from a KSeF export package that were issued outside Firmowid.

  The export also lists the invoices Firmowid itself submitted. Those are recognized
  by their KSeF number, or by their invoice number while the submission still awaits
  KSeF's confirmation, and only their storage date is kept so the next import starts
  after them. An invoice the sales invoice cannot represent or accept is skipped, so it
  does not hold back the rest of the package. It is recorded as a `SkippedKsefSalesInvoice`,
  which shows the organization the invoice is missing until a later import records it.
  Every import starts from the oldest skipped invoice, so it meets the same ones again until
  Firmowid can record them; only those skipped for the first time, or for another reason than
  before, are `newly_skipped`: they fail the job with a `SkippedInvoicesError`, which
  reaches Sentry once, and its retry finds them known. Any other failure fails the job right
  away, which retries the package before the next import can start after it.
  """

  import Firmowid.Ksef.Services.ApiClient, only: [parse_datetime!: 1]

  alias Ash.Error.Invalid
  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SkippedKsefSalesInvoice
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Services.SalesInvoiceParser
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  defmodule SkippedInvoicesError do
    @moduledoc "KSeF sales invoices an import skipped for the first time or for a new reason, with the reason for each."

    defexception [:skipped]

    @type t :: %__MODULE__{skipped: [%{ksef_number: String.t(), reason: String.t()}]}

    @impl true
    # KSeF numbers contain the seller's NIP, so they stay in the job meta, which Sentry does not get.
    def message(%{skipped: skipped}) do
      "Skipped #{length(skipped)} KSeF sales invoice(s) Firmowid cannot import, " <>
        "listed in skipped_ksef_sales_invoices and the job meta: " <>
        (skipped
         |> Enum.frequencies_by(& &1.reason)
         |> Enum.map_join("; ", fn {reason, count} -> "#{reason} ×#{count}" end))
    end
  end

  @doc """
  Imports the package's invoices for the scope's organization and returns counts of
  `created`, `skipped_known` and `skipped_unsupported` invoices, with the KSeF number and
  reason of each unsupported one in `skipped` and of those not skipped before for that reason in
  `newly_skipped`.

  `metadata` maps each KSeF number to its export metadata, `invoices` holds
  `{"<ksef number>.xml", xml}` entries.
  """
  @spec import_package(%{String.t() => map()}, [{String.t(), binary()}], Scope.t()) :: map()
  def import_package(metadata, invoices, %Scope{tenant: organization_id}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }

    # In storage order, so a correction of a correction finds the one it corrects.
    parsed =
      invoices
      |> Enum.map(fn {filename, xml} ->
        ksef_number = String.replace_suffix(filename, ".xml", "")

        stored_at =
          metadata
          |> Map.fetch!(ksef_number)
          |> Map.fetch!("permanentStorageDate")
          |> parse_datetime!()

        {ksef_number, xml, SalesInvoiceParser.parse(xml), stored_at}
      end)
      |> Enum.sort_by(&elem(&1, 3), DateTime)

    known = known_invoices(parsed, scope)
    skipped_before = skipped_before(parsed, scope)

    results =
      Enum.map(parsed, fn {ksef_number, xml, attrs, stored_at} ->
        {ksef_number, import_invoice(ksef_number, xml, attrs, stored_at, known, scope)}
      end)

    clear_skipped(
      for({ksef_number, result} <- results, result in [:created, :known], do: ksef_number),
      scope
    )

    skipped = for {_ksef_number, {:skipped, invoice}} <- results, do: invoice

    %{
      total_in_package: length(results),
      created: Enum.count(results, &match?({_ksef_number, :created}, &1)),
      skipped_known: Enum.count(results, &match?({_ksef_number, :known}, &1)),
      skipped_unsupported: length(skipped),
      skipped: skipped,
      newly_skipped: Enum.reject(skipped, &(skipped_before[&1.ksef_number] == &1.reason))
    }
  end

  # The reason each of the package's invoices was skipped for by an earlier import.
  defp skipped_before(parsed, scope) do
    ksef_numbers = Enum.map(parsed, &elem(&1, 0))

    SkippedKsefSalesInvoice
    |> Ash.Query.filter(ksef_number in ^ksef_numbers)
    |> then(&SkippedKsefSalesInvoice.list!(scope: scope, query: &1))
    |> Map.new(&{&1.ksef_number, &1.reason})
  end

  defp known_invoices(parsed, scope) do
    ksef_numbers = Enum.map(parsed, &elem(&1, 0))

    invoice_numbers =
      for {_ksef_number, xml, attrs, _stored_at} <- parsed,
          number = invoice_number(xml, attrs),
          do: number

    SalesInvoice
    |> Ash.Query.filter(ksef_number in ^ksef_numbers or invoice_number in ^invoice_numbers)
    |> then(&SalesInvoice.list!(%{documents: true}, scope: scope, query: &1))
  end

  defp import_invoice(ksef_number, xml, attrs, stored_at, known, scope) do
    case Enum.find(known, &(&1.ksef_number == ksef_number)) do
      %SalesInvoice{} = own ->
        record_storage_date(own, stored_at, scope)

      nil ->
        with :ok <- check_number_free(invoice_number(xml, attrs), document_kind(attrs), known),
             {:ok, attrs} <- attrs,
             {:ok, _invoice} <- create(attrs, ksef_number, xml, stored_at, scope) do
          :created
        else
          :own_pending ->
            :known

          {:error, reason} ->
            reason = skip_reason(reason)
            record_skipped(ksef_number, xml, reason, stored_at, scope)
            {:skipped, %{ksef_number: ksef_number, reason: reason}}
        end
    end
  end

  # Firmowid's own invoice is recognized by its number also when the parser rejects its kind.
  defp invoice_number(_xml, {:ok, attrs}), do: attrs.invoice_number
  defp invoice_number(xml, {:error, _reason}), do: SalesInvoiceParser.summary(xml).invoice_number

  # A document the parser rejected has no kind to tell what its number is taken by.
  defp document_kind({:ok, attrs}), do: attrs.ksef_invoice_kind
  defp document_kind({:error, _reason}), do: nil

  defp record_skipped(ksef_number, xml, reason, stored_at, scope) do
    xml
    |> SalesInvoiceParser.summary()
    |> Map.merge(%{
      ksef_number: ksef_number,
      reason: reason,
      ksef_permanent_storage_date: DateTime.to_naive(stored_at)
    })
    |> Invoicing.record_skipped_ksef_sales_invoice!(scope: scope)
  end

  # Invoices skipped by an earlier import that this one recorded, e.g. after a fix.
  # Notified, so the inbox drops them right away.
  defp clear_skipped(ksef_numbers, scope) do
    SkippedKsefSalesInvoice
    |> Ash.Query.filter(ksef_number in ^ksef_numbers)
    |> SkippedKsefSalesInvoice.destroy!(scope: scope, bulk_options: [notify?: true])
  end

  # KSeF rejects a repeated number only when the document kind repeats too (error 440), so only an
  # invoice of the same kind takes it. Without a parsed kind, any invoice with the number does, and
  # an invoice Firmowid submitted, numbered and locked before KSeF assigns its KSeF number, wins
  # over another one of that number: it is the document itself.
  defp check_number_free(invoice_number, kind, known) do
    taking =
      Enum.filter(known, fn invoice ->
        invoice.invoice_number == invoice_number and
          (is_nil(kind) or invoice.ksef_invoice_kind == kind)
      end)

    cond do
      Enum.any?(taking, &own_pending?/1) -> :own_pending
      taking == [] -> :ok
      true -> {:error, :invoice_number_taken}
    end
  end

  # One issued outside KSeF is locked too, but KSeF never gets it.
  defp own_pending?(%SalesInvoice{ksef_number: nil, ksef_exemption: nil, locked_at: locked_at}), do: not is_nil(locked_at)

  defp own_pending?(_invoice), do: false

  defp record_storage_date(%SalesInvoice{ksef_permanent_storage_date: nil} = invoice, stored_at, scope) do
    Invoicing.record_sales_invoice_ksef_submission!(
      invoice,
      %{ksef_permanent_storage_date: DateTime.to_naive(stored_at)},
      scope: scope
    )

    :known
  end

  defp record_storage_date(%SalesInvoice{}, _stored_at, _scope), do: :known

  # KSeF stored the invoice when it was issued, so it is locked from then on like a confirmed one.
  defp create(attrs, ksef_number, xml, stored_at, scope) do
    attrs
    |> Map.merge(%{
      ksef_number: ksef_number,
      ksef_invoice_checksum: Ksef.compute_fa3_checksum(xml),
      ksef_permanent_storage_date: DateTime.to_naive(stored_at),
      locked_at: DateTime.truncate(stored_at, :second)
    })
    |> Invoicing.import_sales_invoice_from_ksef(scope: scope)
    |> case do
      {:ok, invoice} -> {:ok, invoice}
      {:error, %Invalid{} = error} -> {:error, error}
      {:error, error} -> raise error
    end
  end

  defp skip_reason({:unsupported, reason}), do: reason
  defp skip_reason(:invoice_number_taken), do: "invoice number already used in Firmowid"

  defp skip_reason(%Invalid{errors: errors}) do
    Enum.map_join(errors, ", ", fn error ->
      message =
        case error do
          %{message: message} when is_binary(message) ->
            Gettext.gettext(Firmowid.Gettext, message, Map.get(error, :vars, []))

          error ->
            Exception.message(error)
        end

      "#{Map.get(error, :field)}: #{message}"
    end)
  end

  defp skip_reason(reason), do: ErrorKind.classify(reason)
end
