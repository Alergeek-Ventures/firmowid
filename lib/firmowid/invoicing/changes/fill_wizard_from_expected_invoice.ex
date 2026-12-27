defmodule Firmowid.Invoicing.Changes.FillWizardFromExpectedInvoice do
  @moduledoc """
  Fills a browser wizard with an expected invoice, ready to be checked and issued.

  Nothing is saved among the invoices until the wizard issues the invoice and links it to the
  expected one (see `Firmowid.Invoicing.Actions.IssueWizardState`).
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Services.ExpectedToInvoice

  @impl true
  def change(changeset, _opts, context) do
    id = Ash.Changeset.get_argument(changeset, :expected_invoice_id)

    case ExpectedToInvoice.fetch(id, Ash.Context.to_opts(context)) do
      {:ok, expected} -> fill(changeset, expected)
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp fill(changeset, expected) do
    attributes =
      expected
      |> ExpectedToInvoice.fields()
      |> Map.merge(ExpectedToInvoice.dates(expected))
      |> Map.merge(%{step: :preview, expected_invoice_id: expected.id})

    changeset
    |> Ash.Changeset.force_change_attributes(attributes)
    |> Ash.Changeset.manage_relationship(:items, ExpectedToInvoice.items(expected), type: :create)
  end
end
