defmodule Firmowid.Invoicing.Matching.Party do
  @moduledoc """
  Who a buyer or a payer may be, told loosely: one client is often saved twice, under a name typed by
  hand and under the one of a register, and a bank writes a third.

  `maybe_same?/2` is for keeping apart what could be mixed up, so in doubt two are the same. It never
  tells that two are the same for sure.
  """

  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.ThirdPartyRole

  defstruct ids: [], words: [], joined: ""

  @type t :: %__MODULE__{ids: [{atom(), String.t()}], words: [String.t()], joined: String.t()}

  # Shorter ones are mostly initials and pieces of legal forms: "sp", "z", "oo", "sa".
  @min_word 3
  # Shorter words are found inside others by chance, or differ from others by one letter.
  @min_alike_word 5
  @alike_word 0.9

  # Legal forms and what many companies have in their names, as `CategoryReview.words/1` writes them.
  @common_words ~w(
    spolka ograniczona odpowiedzialnoscia komandytowa komandytowo akcyjna jawna partnerska cywilna spzoo zoo
    ska psa ltd limited inc llc llp plc gmbh srl sarl sas sro corp corporation company
    firma przedsiebiorstwo zaklad fundacja stowarzyszenie biuro centrum grupa group holding sklep serwis
    handel handlowe handlowa handlowy uslugi uslug uslugowe uslugowa uslugowy produkcja produkcyjne
    produkcyjny produkcyjna wielobranzowe wielobranzowa services service solutions international global
    polska poland polski europe the and und for dla oraz
  )

  @doc """
  Everyone on the buyer's side of a sales document who may pay it: the buyer, as issued and as
  corrected, and the third parties it or its latest correction names there, such as a payer or an
  additional buyer.
  """
  @spec payers_of(SalesInvoice.t()) :: [t(), ...]
  def payers_of(document) do
    corrected =
      if document.latest_correction, do: document.latest_correction.third_parties, else: []

    third_parties =
      for party <- document.third_parties ++ corrected, party.role in ThirdPartyRole.issuable() do
        named(
          [party.full_name, party.given_name, party.surname],
          ids(counterparty: party.counterparty_id, tax: digits(party.tax_id))
        )
      end

    [buyer(document) | third_parties]
  end

  defp buyer(document) do
    named(
      [
        document.effective_buyer_display_name_label,
        document.buyer_full_name,
        document.buyer_display_name,
        document.buyer_given_name,
        document.buyer_surname
      ],
      ids(
        counterparty: document.counterparty_id,
        counterparty: document.effective_counterparty_id,
        tax: digits(document.buyer_id),
        tax: digits(document.effective_buyer_id),
        pesel: digits(document.buyer_pesel),
        pesel: digits(document.effective_buyer_pesel)
      )
    )
  end

  defp ids(ids), do: Enum.reject(ids, fn {_kind, id} -> id in [nil, ""] end)

  @doc "The payer the bank names."
  @spec payer(Transaction.t()) :: t()
  def payer(payment), do: named(payment.debtor_name)

  @doc "Someone known only by a name."
  @spec named(String.t() | nil) :: t()
  def named(name), do: named([name], [])

  @doc "Whoever the title names: an intermediary writes there whom it pays for."
  @spec titled(Transaction.t()) :: t()
  def titled(payment), do: named(payment.remittance_information_unstructured)

  @doc """
  Whether the two may be one: they share a counterparty, the digits of a tax ID, or a word of their
  names that is no legal form and not common in names. A longer word counts also inside the other
  name written without spaces, and with a letter changed.
  """
  @spec maybe_same?(t(), t()) :: boolean()
  def maybe_same?(one, other) do
    Enum.any?(one.ids, &(&1 in other.ids)) or
      Enum.any?(one.words, &in_name?(&1, other)) or Enum.any?(other.words, &in_name?(&1, one))
  end

  defp in_name?(word, name) do
    word in name.words or
      (String.length(word) >= @min_alike_word and
         (String.contains?(name.joined, word) or
            Enum.any?(name.words, &(String.jaro_distance(&1, word) >= @alike_word))))
  end

  defp named(names, ids) do
    words = names |> Enum.flat_map(&CategoryReview.words(&1 || "")) |> Enum.uniq()
    significant = Enum.reject(words, &(String.length(&1) < @min_word or &1 in @common_words))

    # A name of common words alone has nothing else to tell it by.
    %__MODULE__{
      ids: ids,
      words: if(significant == [], do: words, else: significant),
      joined: Enum.join(words)
    }
  end

  # Drops separators and the prefix of a country.
  defp digits(id), do: String.replace(id || "", ~r/\D/, "")
end
