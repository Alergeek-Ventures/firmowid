defmodule Firmowid.Analysis.Validations.OwnEntry do
  @moduledoc """
  Checks that the entry a tag or a category is set on belongs to the organization. The database knows
  only that the tagged row exists, and of a category's entry not even that.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Changeset

  require Ash.Query

  @impl true
  def validate(changeset, _opts, context) do
    resource =
      case Changeset.get_argument_or_attribute(changeset, :entity_type) do
        :sales_invoice -> Firmowid.Invoicing.SalesInvoice
        :cost_invoice -> Firmowid.Invoicing.CostInvoice
        :transaction -> Firmowid.Finances.Transaction
      end

    id = Changeset.get_attribute(changeset, :resource_id)

    # Who may set it is up to the action's policies; here only the organization counts.
    opts = context |> Ash.Context.to_opts() |> Keyword.put(:authorize?, false)

    case resource |> Ash.Query.filter(id == ^id) |> Ash.exists(opts) do
      {:ok, true} ->
        :ok

      {:ok, false} ->
        {:error, field: :resource_id, message: gettext_noop("must belong to the organization")}

      {:error, error} ->
        {:error, error}
    end
  end
end
