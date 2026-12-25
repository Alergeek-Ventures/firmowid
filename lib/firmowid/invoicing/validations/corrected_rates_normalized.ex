defmodule Firmowid.Invoicing.Validations.CorrectedRatesNormalized do
  @moduledoc """
  Passes when a correction should normalize its VAT rates for reverse charge.

  An invoice whose rates are the ones it would be issued with today keeps normalizing in its
  corrections. Two kinds of invoices have other rates: one imported from KSeF, which keeps its
  document's, and one issued in Firmowid with `oo` for a business abroad, before `oo` was left
  to domestic reverse charge. A correction restates such lines as they were issued, or with
  another rate the user chooses, so it normalizes them only when it changes the reverse charge
  itself. `PrepareCorrection` stores the corrected state as `invoice_reference`; without it the
  condition passes.
  """
  use Ash.Resource.Validation

  alias Firmowid.Invoicing.Changes.NormalizeReverseChargeVatRates

  @doc "Checks the corrected state's rates and whether the reverse charge changes."
  @spec validate(Ash.Changeset.t(), keyword(), Ash.Resource.Validation.Context.t()) ::
          :ok | {:error, keyword()}
  @impl true
  def validate(changeset, _opts, _context) do
    if keeps_rates?(changeset),
      do: {:error, field: :sales_invoice_items, message: "keeps the corrected invoice's rates"},
      else: :ok
  end

  @doc "Whether the changeset is a correction whose lines keep the rates given for them."
  @spec keeps_rates?(Ash.Changeset.t()) :: boolean()
  def keeps_rates?(changeset) do
    case changeset.context[:invoice_reference] do
      %{is_reverse_charge: reverse_charge?, sales_invoice_items: items} ->
        Ash.Changeset.get_attribute(changeset, :is_reverse_charge) == reverse_charge? and
          not normalized?(items, changeset, reverse_charge?)

      _no_reference ->
        false
    end
  end

  # A correction keeps the corrected invoice's buyer, so its own gives the corrected lines' rate.
  defp normalized?(items, changeset, true) do
    rate = NormalizeReverseChargeVatRates.target_rate(changeset, true)
    Enum.all?(items, &(&1.vat_rate == rate))
  end

  defp normalized?(items, _changeset, _no_reverse_charge), do: Enum.all?(items, &(&1.vat_rate != "oo"))
end
