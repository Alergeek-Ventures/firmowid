defmodule FirmowidWeb.Onboarding.Utilities.CardData do
  @moduledoc """
  What the company card and the form of the sign-up steps show of a company: formatted rows,
  and the data of a saved onboarding draft in the card's shape.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.LegalForm
  alias Firmowid.Core.Nip
  alias FirmowidWeb.Organization.Components.CompanyCard

  @type card :: %{name: String.t() | nil, legal_form: String.t() | nil, rows: [map()]}

  @doc "Writes a NIP in groups: 999 179 20 98."
  @spec format_nip(String.t()) :: String.t()
  def format_nip(nip) do
    digits = nip |> Nip.normalize_digits() |> String.slice(0, 10)

    [3, 3, 2, 2]
    |> Enum.map_reduce(digits, fn size, rest ->
      {String.slice(rest, 0, size), String.slice(rest, size..-1//1)}
    end)
    |> elem(0)
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(" ")
  end

  @doc "The rows of the card, in the order given, without those that have no value yet."
  @spec rows(keyword()) :: [%{label: String.t(), value: String.t()}]
  def rows(pairs) do
    for {key, value} <- pairs, is_binary(value), String.trim(value) != "" do
      %{label: label(key), value: String.trim(value)}
    end
  end

  defp label(:Address), do: gettext("Address")
  defp label(key), do: Atom.to_string(key)

  @doc """
  Writes the legal forms a name ends in as their statutory abbreviations (`sp. z o.o.`, `S.A.`, `sp.k.`, ...), whatever
  the case and the spelling the visitor or the register used, and leaves a note such as `w likwidacji` after them.
  The rest of the name keeps its case (see `Firmowid.Core.LegalForm`).
  """
  @spec abbreviate_form(String.t() | nil) :: String.t() | nil
  defdelegate abbreviate_form(name), to: LegalForm, as: :abbreviate

  @doc """
  Splits a company's name from its legal form, so the form can stand beside the name in a lighter
  type. A name without a form comes back whole.
  """
  @spec split_name(String.t() | nil) :: {String.t() | nil, String.t() | nil}
  def split_name(name) do
    %{base_name: base, legal_form: form} = CompanyCard.split_name(name)
    {base, form}
  end

  @doc "Names an industry as the tile of the industry step and the industry stamp do."
  @spec industry_name(:services | :gastronomy | :retail) :: String.t()
  def industry_name(:services), do: pgettext("registration", "Services")
  def industry_name(:gastronomy), do: pgettext("registration", "Gastronomy")
  def industry_name(:retail), do: pgettext("registration", "Retail")

  @doc "Names the VAT status of a company; nil while it is not known."
  @spec vat_label(boolean() | nil) :: String.t() | nil
  def vat_label(true), do: pgettext("registration", "Active VAT payer")
  def vat_label(false), do: pgettext("registration", "Exempt from VAT")
  def vat_label(nil), do: nil

  @doc "The card of a saved draft: the company as the visitor confirmed it."
  @spec from_draft(struct() | nil) :: card()
  def from_draft(nil), do: %{name: nil, legal_form: nil, rows: []}

  def from_draft(draft) do
    {name, legal_form} = split_name(draft.name)
    snapshot = draft.registry_snapshot || %{}

    %{
      name: name,
      legal_form: legal_form,
      bills_hourly: draft.bills_hourly,
      bank_state: draft.bank_state,
      ksef_state: draft.ksef_state,
      rows:
        rows(
          NIP: format_nip(draft.nip || ""),
          Address: draft.address,
          PKD: snapshot["activity"],
          VAT: vat_label(draft.is_vat_payer)
        )
    }
  end

  @doc "The stamps a draft has earned, for the card."
  @spec stamped(struct() | nil) :: [:industry | :ksef | :bank]
  def stamped(nil), do: []

  def stamped(draft) do
    # The industry stamp is earned by saving an industry, whenever the visitor looks at the card:
    # gating it on the furthest step reached would hide a saved industry on an earlier step.
    Enum.reject(
      [
        if(draft.industry, do: :industry),
        if(draft.ksef_state == :connected, do: :ksef),
        if(draft.bank_state == :connected, do: :bank)
      ],
      &is_nil/1
    )
  end
end
