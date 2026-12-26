defmodule Firmowid.Invoicing.Validations.CheckInvoiceNumberFree do
  @moduledoc """
  Checks that no other invoice of the organization has the requested number, whatever its kind.

  KSeF rejects a repeated number only when the document kind repeats too, so `invoice_number_per_org`
  lets a number repeat across kinds and the import records such documents. An invoice Firmowid
  issues keeps numbering the whole organization, as it did when the number alone was unique.

  No index stops two kinds issued at the same moment, so every action that numbers an invoice runs
  the check twice: first with its other validations, then with `before_action?: true`, inside the
  transaction that `Changes.LockIssuance` made wait for the organization's other issuances. An
  import from KSeF takes no lock.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.SalesInvoice

  require Ash.Query

  @message gettext_noop("the invoice number already exists for this organization")

  @doc "Checks the requested number against every invoice of the organization."
  @spec validate(Ash.Changeset.t(), keyword(), Ash.Resource.Validation.Context.t()) ::
          :ok | {:error, keyword()}
  @impl true
  def validate(changeset, _opts, context) do
    case Ash.Changeset.get_attribute(changeset, :invoice_number) do
      nil -> :ok
      number -> check(number, changeset.data.id, Ash.Context.to_opts(context))
    end
  end

  # The check stands where the database's single unique index on the number stood, which saw every
  # invoice of the organization whatever the caller may read.
  defp check(number, id, opts) do
    query = Ash.Query.filter(SalesInvoice, invoice_number == ^number)
    # An invoice being issued or finalized may already hold its number.
    query = if id, do: Ash.Query.filter(query, id != ^id), else: query
    taken? = Ash.exists?(query, Keyword.put(opts, :authorize?, false))

    if taken?, do: {:error, field: :invoice_number, message: @message}, else: :ok
  end
end
