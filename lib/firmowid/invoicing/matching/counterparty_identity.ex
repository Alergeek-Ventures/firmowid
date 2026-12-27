defmodule Firmowid.Invoicing.Matching.CounterpartyIdentity do
  @moduledoc """
  Tells whether two documents may be of one counterparty, for the cases where taking two companies
  for one is harmless and taking one for two is not.

  One thing they share is enough: a tax ID, a PESEL, a name, an account, an e-mail address or the
  counterparty in Firmowid. The same company may have a display name on one invoice only, and a
  correction may have changed its data, so both the original and the corrected ones count.
  """

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyDetection

  @type t :: MapSet.t({atom(), String.t()})

  @doc "The calculations `of/1` compares, to load on the invoices of that side."
  @spec load(CostInvoice | SalesInvoice) :: [atom()]
  def load(CostInvoice),
    do: [:effective_seller, :effective_seller_display_name, :effective_seller_nip, :effective_account_number]

  def load(SalesInvoice),
    do: [:effective_counterparty_id, :effective_buyer_id, :effective_buyer_pesel, :effective_buyer_display_name_label]

  @doc "Everything that identifies the document's counterparty."
  @spec of(CostInvoice.t() | SalesInvoice.t()) :: t()
  def of(%CostInvoice{} = invoice) do
    identities(
      counterparty: [invoice.counterparty_id],
      tax_id: tax_ids([invoice.seller_nip, invoice.effective_seller_nip]),
      name:
        names([
          invoice.seller,
          invoice.seller_display_name,
          invoice.effective_seller,
          invoice.effective_seller_display_name
        ]),
      account: Enum.map([invoice.account_number, invoice.effective_account_number], &AccountNumber.key/1),
      email: emails([invoice.seller_email])
    )
  end

  def of(%SalesInvoice{} = invoice) do
    identities(
      counterparty: [invoice.counterparty_id, invoice.effective_counterparty_id],
      tax_id: tax_ids([invoice.buyer_id, invoice.effective_buyer_id]),
      pesel:
        Enum.map(
          [invoice.buyer_pesel, invoice.effective_buyer_pesel],
          &IdentifierNormalization.normalize_pesel/1
        ),
      name:
        names([
          invoice.buyer_full_name,
          invoice.buyer_display_name,
          "#{invoice.buyer_given_name} #{invoice.buyer_surname}",
          invoice.effective_buyer_display_name_label
        ]),
      email: emails([invoice.buyer_email])
    )
  end

  @doc "Whether the two share anything."
  @spec same?(t(), t()) :: boolean()
  def same?(identities, others), do: not MapSet.disjoint?(identities, others)

  defp identities(by_kind),
    do: for({kind, values} <- by_kind, value <- values, value != nil, into: MapSet.new(), do: {kind, value})

  # The same number is written with and without the prefix of its country.
  defp tax_ids(values) do
    for value <- values,
        tax_id = IdentifierNormalization.normalize_tax_id(value),
        spelling <- [tax_id, String.replace(tax_id, ~r/^[A-Z]{2}/, "")],
        do: spelling
  end

  defp names(values), do: Enum.map(values, &CounterpartyDetection.normalize_name/1)

  defp emails(values), do: for(value <- values, value not in [nil, ""], do: value |> String.trim() |> String.downcase())
end
