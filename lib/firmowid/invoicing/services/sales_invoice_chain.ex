defmodule Firmowid.Invoicing.Services.SalesInvoiceChain do
  @moduledoc """
  The chain of a sales invoice and its corrections, in the order they became final.

  Corrections are stored as sibling rows that all point to the original document
  through `corrected_invoice_id`, as FA(3) points every correction at the original.
  They follow each other in the order KSeF stored them, or in which they were issued outside KSeF
  (`locked_at` holds both), and a correction
  that is not locked yet, on its way to KSeF, comes last. The `corrections` relationship
  loads them in this order and `precedes?/2` compares two of them by it.

  Each correction corrects the state before it: the latest correction preceding it, or
  the original. The invoice's current state is its `latest_correction`, which counts only
  issued corrections (see `SalesInvoice`).
  """

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceCorrectionShare

  @spec root_invoice(SalesInvoice.t(), keyword()) :: SalesInvoice.t()
  def root_invoice(%SalesInvoice{ksef_invoice_kind: kind, corrected_invoice: %SalesInvoice{} = root}, _opts)
      when is_correction_kind(kind) do
    root
  end

  def root_invoice(%SalesInvoice{ksef_invoice_kind: kind, corrected_invoice_id: corrected_invoice_id}, opts)
      when is_correction_kind(kind) and is_binary(corrected_invoice_id) do
    SalesInvoice.by_id!(corrected_invoice_id, opts)
  end

  def root_invoice(%SalesInvoice{} = invoice, _opts), do: invoice

  @doc """
  Whether correction `a` comes before correction `b` in their chain, as the `corrections`
  relationship orders them. `b` may be a correction not saved yet, without `inserted_at`.
  """
  @spec precedes?(map(), map()) :: boolean()
  def precedes?(a, b) do
    case {a.locked_at, b.locked_at} do
      {nil, nil} -> inserted_before?(a, b)
      {nil, _locked_at} -> false
      {_locked_at, nil} -> true
      {locked_at, locked_at} -> inserted_before?(a, b)
      {a_locked_at, b_locked_at} -> DateTime.before?(a_locked_at, b_locked_at)
    end
  end

  defp inserted_before?(_a, %{inserted_at: nil}), do: true

  defp inserted_before?(a, b) do
    case DateTime.compare(a.inserted_at, b.inserted_at) do
      :eq -> a.id < b.id
      order -> order == :lt
    end
  end

  @doc """
  Returns the first of `invoice`'s loaded corrections that KSeF has not numbered, or `nil`. The next
  correction of the invoice waits for it, since it would correct a state KSeF does not hold. One
  issued outside KSeF is final at once, so nothing waits for it.
  """
  @spec correction_awaiting_ksef(SalesInvoice.t()) :: SalesInvoice.t() | nil
  def correction_awaiting_ksef(%SalesInvoice{corrections: corrections}) when is_list(corrections),
    do: Enum.find(corrections, &(is_nil(&1.ksef_number) and is_nil(&1.ksef_exemption)))

  @doc """
  Returns the state `correction` corrects: the latest of `invoice`'s loaded corrections
  preceding it, or `invoice` itself.
  """
  @spec state_before(SalesInvoice.t(), map()) :: SalesInvoice.t()
  def state_before(%SalesInvoice{corrections: corrections} = invoice, correction) when is_list(corrections) do
    corrections
    |> Enum.filter(&(&1.id != correction.id and precedes?(&1, correction)))
    |> List.last(invoice)
  end

  @doc """
  Returns the state of an advance invoice that `settlement` (ROZ) deducts: the one KSeF held when it
  stored the settlement, which is the latest of `advance`'s loaded corrections stored before it, or
  `advance` itself. A later correction leaves the settlement as it is. `settlement` may be one not
  saved yet, without `inserted_at`.
  """
  @spec settled_state(SalesInvoice.t(), map()) :: SalesInvoice.t()
  def settled_state(%SalesInvoice{corrections: corrections} = advance, settlement) when is_list(corrections) do
    stored = Enum.reject(corrections, &is_nil(&1.ksef_number))
    state_before(%{advance | corrections: stored}, settlement)
  end

  @doc """
  Returns the shares of the collective corrections KSeF stored before `settlement`, which
  `settled_state/2` leaves out. `advance` needs `collective_correction_shares` loaded, each with its
  `correction`.
  """
  @spec settled_shares(SalesInvoice.t(), map()) :: [SalesInvoiceCorrectionShare.t()]
  def settled_shares(%SalesInvoice{collective_correction_shares: shares}, settlement) when is_list(shares),
    do: Enum.filter(shares, &precedes?(&1.correction, settlement))

  @doc """
  Returns `invoice`'s loaded corrections, each with the state it corrects as its
  `reference_invoice` and `invoice` as its `corrected_invoice`.
  """
  @spec annotate(SalesInvoice.t()) :: [SalesInvoice.t()]
  def annotate(%SalesInvoice{corrections: corrections} = invoice) when is_list(corrections) do
    corrections
    |> Enum.zip([invoice | corrections])
    |> Enum.map(fn {correction, reference} ->
      %{correction | reference_invoice: reference, corrected_invoice: invoice}
    end)
  end

  @doc """
  Fetches the publicly authorized root invoice chain for a root share token.
  """
  @spec fetch_public_shared_chain!(Ash.UUID.t(), String.t(), keyword()) :: [SalesInvoice.t()]
  def fetch_public_shared_chain!(root_invoice_id, root_share_token, opts) do
    root_invoice_id
    |> SalesInvoice.query_to_public_shared_chain(root_share_token, opts)
    |> Ash.Query.load([
      :net_value,
      :vat_value,
      :amount,
      :amount_due,
      :settlement_entries,
      :third_parties,
      :buyer_display_name_label,
      :is_paid_on_issue,
      :is_paid_advance_correction,
      :payment_date,
      sales_invoice_items: [:net_value, :vat_value, :gross_value]
    ])
    |> then(
      &SalesInvoice.public_shared_chain!(
        root_invoice_id,
        root_share_token,
        Keyword.put(opts, :query, &1)
      )
    )
    |> assemble_public_shared_chain()
  end

  defp assemble_public_shared_chain([]), do: []

  defp assemble_public_shared_chain(invoices) do
    {[root], corrections} = Enum.split_with(invoices, &is_nil(&1.corrected_invoice_id))

    root = %{root | corrections: Enum.sort(corrections, &precedes?/2), reference_invoice: nil}
    annotated_corrections = root |> annotate() |> Enum.map(&%{&1 | corrections: []})

    [%{root | corrections: annotated_corrections} | annotated_corrections]
  end
end
