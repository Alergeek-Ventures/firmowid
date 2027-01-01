defmodule Firmowid.Analysis.EntityTag do
  @moduledoc """
  Polymorphic join between tag definitions and taggable entities
  (transactions, sales invoices, cost invoices).

  Uses AshPostgres `polymorphic? true`, with per-action table context selecting
  `sales_invoice_entity_tags`, `cost_invoice_entity_tags`, or `transaction_entity_tags`.

  A tag's `kind` is `:project` (requires a `TagDefinition`), `:company` (the built-in
  "firma" category), `:taxes`, or `:internal` (excluded from calculations). Per-table database
  triggers enforce mutually exclusive categories: one or more project tags,
  company, taxes, or internal. Several projects share the entity's amount in proportion to their
  `weight`, equally without weights. `assignment_source` separates human tags from automatic ones
  (`:jev`, a historical name of the classifier's source).
  """
  use Ash.Resource,
    domain: Firmowid.Analysis,
    fragments: [
      Firmowid.Analysis.EntityTag.Persistence,
      Firmowid.Analysis.EntityTag.Policies
    ]

  alias Firmowid.Analysis.Validations.OwnEntry
  alias Firmowid.Invoicing
  alias Firmowid.Scope

  require Ash.Query

  code_interface do
    define :read
    define :destroy
    define :set_entity_category
    define :set_entity_project_tags
    define :clear_entity_tags
    define :tag
    define :create_classified
    define :list
    define :assign_if_unassigned
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      description "List tags for an entity type, optionally restricted to resource IDs."

      argument :entity_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

      argument :resource_ids, {:array, :uuid}

      prepare fn query, _context ->
        # A permission check runs the action without its arguments.
        query =
          case Ash.Query.get_argument(query, :entity_type) do
            nil ->
              query

            type ->
              Ash.Query.set_context(query, %{data_layer: %{table: table_for_entity_type(type)}})
          end

        case Ash.Query.get_argument(query, :resource_ids) do
          nil -> query
          ids -> Ash.Query.filter(query, resource_id in ^ids)
        end
      end
    end

    action :assign_if_unassigned, {:array, :struct} do
      description "Lock an entity and assign classification shares only if it has no tags."

      argument :entity_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

      argument :resource_id, :uuid, allow_nil?: false
      argument :shares, {:array, :map}, allow_nil?: false

      run fn input, context ->
        with_locked_entity(input.arguments, context, fn scope ->
          case list!(
                 %{
                   entity_type: input.arguments.entity_type,
                   resource_ids: [input.arguments.resource_id]
                 },
                 scope: scope
               ) do
            [] ->
              tags =
                Enum.map(input.arguments.shares, fn share ->
                  create_classified!(
                    Map.merge(share, %{
                      entity_type: input.arguments.entity_type,
                      resource_id: input.arguments.resource_id
                    }),
                    scope: scope
                  )
                end)

              {:ok, tags}

            _ ->
              {:ok, []}
          end
        end)
      end
    end

    create :create_classified do
      description "Append a classification share; orchestration locks and verifies the entity is unassigned."
      accept [:kind, :resource_id, :tag_definition_id]

      argument :entity_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

      validate OwnEntry, only_when_valid?: true

      change set_attribute(:assignment_source, :jev)

      change fn changeset, _context ->
        type = Ash.Changeset.get_argument(changeset, :entity_type)
        Ash.Changeset.set_context(changeset, %{data_layer: %{table: table_for_entity_type(type)}})
      end
    end

    create :tag do
      description "Create an entity tag in the tag table of its entity type."
      primary? true
      accept [:kind, :resource_id, :tag_definition_id, :weight]

      argument :entity_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

      validate OwnEntry, only_when_valid?: true

      change fn changeset, _context ->
        type = Ash.Changeset.get_argument(changeset, :entity_type)
        Ash.Changeset.set_context(changeset, %{data_layer: %{table: table_for_entity_type(type)}})
      end
    end

    action :set_entity_category, {:array, :struct} do
      constraints items: [instance_of: __MODULE__]

      description """
      Sets a built-in category (:company, :taxes or :internal) on an entity.
      Clears any existing tags first to maintain mutual exclusivity.
      """

      argument :entity_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

      argument :resource_id, :uuid, allow_nil?: false

      argument :kind, :atom,
        allow_nil?: false,
        constraints: [one_of: [:company, :taxes, :internal]]

      run fn input, context ->
        input.arguments
        |> with_locked_entity(context, fn scope ->
          clear_tags(input.arguments, scope)

          {:ok, [tag!(Map.take(input.arguments, [:entity_type, :resource_id, :kind]), scope: scope)]}
        end)
        |> broadcast_change(context)
      end
    end

    action :set_entity_project_tags, {:array, :struct} do
      constraints items: [instance_of: __MODULE__]

      description """
      Sets project tags on an entity, replacing any existing tags.
      Pass an empty list of tag_definition_ids to remove all tags.
      The projects share the entity's amount equally, or in proportion to `weights`, one per
      tag_definition_id in the same order.
      """

      primary? true

      argument :entity_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

      argument :resource_id, :uuid, allow_nil?: false
      argument :tag_definition_ids, {:array, :uuid}, allow_nil?: false
      argument :weights, {:array, :decimal}, constraints: [items: [greater_than: 0]]

      validate fn input, _context ->
        ids = Ash.ActionInput.get_argument(input, :tag_definition_ids)
        weights = Ash.ActionInput.get_argument(input, :weights)

        # Missing ids are reported as required on their own.
        if ids == nil or weights == nil or length(ids) == length(weights),
          do: :ok,
          else: {:error, field: :weights, message: "must have one weight per tag_definition_id"}
      end

      run fn input, context ->
        ids = input.arguments.tag_definition_ids
        weights = input.arguments[:weights] || Enum.map(ids, fn _id -> nil end)

        input.arguments
        |> with_locked_entity(context, fn scope ->
          clear_tags(input.arguments, scope)

          tags =
            Enum.zip_with(ids, weights, fn tag_def_id, weight ->
              tag!(
                %{
                  entity_type: input.arguments.entity_type,
                  kind: :project,
                  resource_id: input.arguments.resource_id,
                  tag_definition_id: tag_def_id,
                  weight: weight
                },
                scope: scope
              )
            end)

          {:ok, tags}
        end)
        |> broadcast_change(context)
      end
    end

    action :clear_entity_tags, :integer do
      description "Removes all tags from an entity. Returns the count of deleted rows."

      argument :entity_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

      argument :resource_id, :uuid, allow_nil?: false

      run fn input, context ->
        input.arguments
        |> with_locked_entity(context, &{:ok, clear_tags(input.arguments, &1)})
        |> broadcast_change(context)
      end
    end
  end

  @entity_type_tables %{
    sales_invoice: "sales_invoice_entity_tags",
    cost_invoice: "cost_invoice_entity_tags",
    transaction: "transaction_entity_tags"
  }

  @doc "Returns the tag table backing an entity type."
  @spec table_for_entity_type(atom()) :: String.t()
  def table_for_entity_type(entity_type), do: Map.fetch!(@entity_type_tables, entity_type)

  @doc """
  Subscribes the calling process to changes a person or the assistant makes to entries' tags in one
  organization. Subscribers get `:entity_tags_changed` and reload the tags they show.
  """
  @spec subscribe(Ash.UUID.t()) :: :ok | {:error, term()}
  def subscribe(organization_id), do: Phoenix.PubSub.subscribe(Firmowid.PubSub, topic(organization_id))

  @doc """
  Tells subscribers that tags changed, unless the change failed. An action that sets tags inside its
  own transaction calls it again after the commit, when the new tags can be read.
  """
  @spec broadcast_change(result, %{tenant: Ash.UUID.t()}) :: result
        when result: {:ok, term()} | {:error, term()}
  def broadcast_change({:ok, _result} = success, context) do
    Phoenix.PubSub.broadcast(Firmowid.PubSub, topic(context.tenant), :entity_tags_changed)
    success
  end

  def broadcast_change(failure, _context), do: failure

  defp topic(organization_id), do: "entity_tags:#{organization_id}"

  # Locks the tagged entity, so concurrent changes of its tags apply one after another.
  defp with_locked_entity(%{entity_type: type, resource_id: id}, context, fun) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    resource =
      case type do
        :sales_invoice -> Firmowid.Invoicing.SalesInvoice
        :cost_invoice -> Firmowid.Invoicing.CostInvoice
        :transaction -> Firmowid.Finances.Transaction
      end

    case Ash.DataLayer.transaction(
           resource,
           fn ->
             query = resource |> Ash.Query.new() |> Ash.Query.lock(:for_update)

             case type do
               :sales_invoice ->
                 Invoicing.get_sales_invoice!(id, scope: scope, query: query)

               :cost_invoice ->
                 Invoicing.get_cost_invoice!(id, scope: scope, query: query)

               :transaction ->
                 Firmowid.Finances.get_transaction!(id, scope: scope, query: query)
             end

             fun.(scope)
           end,
           nil,
           %{type: :custom, metadata: %{}, tenant: scope.tenant},
           rollback_on_error?: true
         ) do
      {:ok, result} -> result
      {:error, error} -> {:error, error}
    end
  end

  # Deletes all tags of an entity and returns their count.
  defp clear_tags(%{entity_type: type, resource_id: id}, scope) do
    table = table_for_entity_type(type)

    query =
      __MODULE__
      |> Ash.Query.set_context(%{data_layer: %{table: table}})
      |> Ash.Query.filter(resource_id == ^id)

    result =
      __MODULE__.destroy(query, %{},
        scope: scope,
        context: %{data_layer: %{table: table}},
        # The query interface sets `return_records?` from this option, overriding bulk options.
        return_destroyed?: true,
        bulk_options: [strategy: :stream, return_errors?: true, stop_on_error?: true]
      )

    case result do
      %Ash.BulkResult{status: :success, records: records} -> length(records || [])
      %Ash.BulkResult{errors: errors} -> raise Ash.Error.to_error_class(errors)
    end
  end
end
