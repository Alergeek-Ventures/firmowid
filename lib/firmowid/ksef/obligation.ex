defmodule Firmowid.Ksef.Obligation do
  @moduledoc """
  Whether a sales invoice must be issued in KSeF (art. 106ga of the Polish VAT act). Every path that
  issues an invoice asks here, so none of them decides on its own.

  * `:required` - the invoice is issued in KSeF.
  * `:optional` - KSeF is voluntary (art. 106ga(4)): the issuer chooses.
  * `:excluded` - KSeF does not take the invoice. No sale Firmowid issues today is excluded.
  * `:unknown` - the invoice's data contradict each other, so it cannot leave KSeF until they are
    corrected.

  The only exemption recognized so far is a sale to a natural person who does not buy for a business
  (art. 106ga(2)(4)), stored as `:consumer` in the invoice's `ksef_exemption`. The buyer type
  alone says who the buyer is; the user confirms the private purpose when issuing. A missing tax ID,
  a foreign buyer, the currency, the VAT rate or a missing KSeF connection exempt nothing.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Nip

  @type t :: :required | :optional | :excluded | :unknown

  # Branches, units and employees of a company or an authority, which a private buyer does not have.
  # FA(3)'s recipient is a branch of the buyer; another recipient has the role `:other`.
  @business_party_roles [:recipient, :employee, :local_government_unit, :vat_group_member]

  @doc """
  The obligation of a new invoice, from its `buyer_type`, `buyer_id`, `buyer_country` and
  `third_parties` when they are loaded.
  """
  @spec of_invoice(map()) :: t()
  def of_invoice(invoice) do
    buyer = of_buyer(invoice.buyer_type, invoice.buyer_country, invoice.buyer_id)

    strictest([buyer | invoice |> parties() |> Enum.map(&of_party/1)])
  end

  @doc """
  The obligation of a correction of `original`, whose `corrections` are loaded.

  It never follows from how the original was issued alone: once KSeF holds the invoice or any of its
  corrections, the next one goes there too, and an invoice issued outside KSeF is corrected outside
  it only when its sale is exempt itself. An invoice to a business from before KSeF was mandatory is
  therefore corrected in KSeF, which takes a correction of an invoice without a KSeF number.
  """
  @spec of_correction(map(), map()) :: t()
  def of_correction(original, correction) do
    if Enum.any?([original | original.corrections], &in_ksef?/1),
      do: :required,
      else: strictest([of_invoice(original), of_invoice(correction)])
  end

  @doc "Whether the obligation lets the invoice be issued outside KSeF."
  @spec outside_ksef_allowed?(t()) :: boolean()
  def outside_ksef_allowed?(obligation), do: obligation in [:optional, :excluded]

  @doc "The untranslated message telling why an invoice cannot be issued outside KSeF."
  @spec refusal(:required | :unknown) :: String.t()
  def refusal(:required), do: gettext_noop("This invoice must be issued in KSeF.")

  def refusal(:unknown),
    do:
      gettext_noop(
        "It is unclear whether the buyer is a private person or a business. Correct the buyer's details, or issue the invoice in KSeF."
      )

  defp of_buyer(:company, _country, _tax_id), do: :required

  # A Polish NIP on a private person points to a business, so the details need a decision.
  defp of_buyer(:individual, country, tax_id) when country in [nil, "PL"] and is_binary(tax_id),
    do: if(Nip.valid?(tax_id), do: :unknown, else: :optional)

  defp of_buyer(:individual, _country, _tax_id), do: :optional
  defp of_buyer(_type, _country, _tax_id), do: :unknown

  defp of_party(%{role: :co_buyer} = party), do: of_buyer(party.type, party.country, party.tax_id)
  defp of_party(%{role: role}) when role in @business_party_roles, do: :unknown
  defp of_party(_party), do: :optional

  defp parties(%{third_parties: parties}) when is_list(parties), do: parties
  defp parties(_invoice), do: []

  defp strictest(obligations) do
    cond do
      :required in obligations -> :required
      :unknown in obligations -> :unknown
      true -> :optional
    end
  end

  defp in_ksef?(invoice), do: not is_nil(invoice.ksef_number) or not is_nil(invoice.ksef_offline_xml)
end
