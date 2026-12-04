defmodule Firmowid.Invoicing.Validations.KeepInvoicedTaxId do
  @moduledoc """
  Keeps the tax ID and country of a counterparty that has invoices.

  Invoices are linked to a counterparty by its tax ID, so a different number would
  leave them with another company. A mistyped number can be corrected while the
  counterparty has no invoices; a counterparty without a number may always get one.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  @impl true
  def validate(changeset, _opts, context) do
    counterparty = changeset.data

    case changed_field(changeset, counterparty) do
      nil ->
        :ok

      field ->
        if has_invoices?(counterparty, context) do
          {:error,
           field: field,
           message:
             gettext_noop(
               "cannot be changed because this counterparty already has invoices. Archive it and add a new one with the correct details. Invoices that carry the new counterparty's number will be linked to it automatically; the current ones stay with the archived counterparty."
             )}
        else
          :ok
        end
    end
  end

  defp changed_field(_changeset, %{normalized_tax_id: nil}), do: nil

  # A new country or type also changes or clears the number, so the error goes where the user changed it.
  defp changed_field(changeset, counterparty) do
    cond do
      Ash.Changeset.get_attribute(changeset, :normalized_tax_id) == counterparty.normalized_tax_id and
          Ash.Changeset.get_attribute(changeset, :country) == counterparty.country ->
        nil

      Ash.Changeset.get_attribute(changeset, :type) != counterparty.type ->
        :type

      Ash.Changeset.get_attribute(changeset, :country) != counterparty.country ->
        :country

      true ->
        :tax_id
    end
  end

  # Invoices the actor cannot read still bind the number, so the check skips authorization.
  defp has_invoices?(counterparty, context) do
    opts = context |> Ash.Context.to_opts() |> Keyword.put(:authorize?, false)

    counterparty
    |> Ash.load!(:has_invoices, opts)
    |> Map.fetch!(:has_invoices)
  end
end
