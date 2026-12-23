defmodule Firmowid.Core.Validations.InvoiceNumberExample do
  @moduledoc """
  Validates that the attributes under `:attributes` hold a number whose format new invoices can
  continue (`Firmowid.Invoicing.SalesInvoice.NumberFormat`), or nothing.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.SalesInvoice.NumberFormat

  @impl true
  def validate(changeset, opts, _context) do
    opts[:attributes]
    |> Enum.reject(fn attribute ->
      example = Ash.Changeset.get_attribute(changeset, attribute)
      is_nil(example) or NumberFormat.parse(example) != :error
    end)
    |> case do
      [] -> :ok
      invalid -> {:error, Enum.map(invalid, &[field: &1, message: message()])}
    end
  end

  defp message, do: gettext_noop("must hold a number and the year, such as 1/12/2026 or FV/1/2026")
end
