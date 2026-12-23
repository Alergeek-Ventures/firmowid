defmodule FirmowidWeb.Analysis.Utilities.EntryCategoryChanges do
  @moduledoc """
  Applies the category selector's events to one invoice or transaction: a new
  project, the built-in company, taxes or omitted category, clearing, or
  toggling one of the given projects.
  """

  alias Firmowid.Analysis
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  @type entry :: SalesInvoice.t() | CostInvoice.t() | Transaction.t()

  @doc """
  Applies a selector event to the entry; only the given projects may be added, any assigned one removed.
  Removing a project keeps the proportions of the others; adding one divides the entry equally.
  """
  @spec change(String.t(), map(), entry(), [TagDefinition.t()], Scope.t()) ::
          {:ok, term()} | {:error, term()}
  def change("create-category", %{"name" => name}, entry, _projects, scope) do
    entry
    |> entity_arguments()
    |> Map.put(:name, name)
    |> TagDefinition.create_for_entry(scope: scope)
  end

  def change("clear-entity-tags", _params, entry, _projects, scope) do
    EntityTag.clear_entity_tags(entity_arguments(entry), scope: scope)
  end

  def change("set-entity-category", %{"kind" => kind}, entry, _projects, scope)
      when kind in ["company", "taxes", "internal"] do
    entry
    |> entity_arguments()
    |> Map.put(:kind, kind)
    |> EntityTag.set_entity_category(scope: scope)
  end

  def change("toggle-project-tag", %{"tag_definition_id" => id}, entry, projects, scope) do
    current = Enum.filter(entry.entity_tags, &(&1.kind == :project))

    cond do
      Enum.any?(current, &(&1.tag_definition_id == id)) ->
        remaining = Enum.reject(current, &(&1.tag_definition_id == id))

        set_projects(
          entry,
          Enum.map(remaining, & &1.tag_definition_id),
          weights(remaining),
          scope
        )

      Enum.any?(projects, &(&1.id == id)) ->
        set_projects(entry, [id | Enum.map(current, & &1.tag_definition_id)], nil, scope)

      true ->
        {:error, :invalid_category}
    end
  end

  def change(_event, _params, _entry, _projects, _scope), do: {:error, :invalid_category}

  defp set_projects(entry, ids, weights, scope) do
    entry
    |> entity_arguments()
    |> Map.merge(%{tag_definition_ids: ids, weights: weights})
    |> EntityTag.set_entity_project_tags(scope: scope)
  end

  # The project left alone takes the whole entry, so it needs no weight.
  defp weights([_, _ | _] = tags), do: if(Enum.all?(tags, & &1.weight), do: Enum.map(tags, & &1.weight))

  defp weights(_tags), do: nil

  @doc "Identifies the entry for entity tag actions."
  @spec entity_arguments(entry()) :: %{entity_type: atom(), resource_id: String.t()}
  def entity_arguments(entry), do: %{entity_type: Analysis.entity_type(entry), resource_id: entry.id}
end
