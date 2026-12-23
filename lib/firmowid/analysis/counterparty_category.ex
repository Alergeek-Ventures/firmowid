defmodule Firmowid.Analysis.CounterpartyCategory do
  @moduledoc """
  Category the owner confirmed for one counterparty's income or expenses.

  Analysis applies the rule to every entry of that counterparty, including new
  ones, so the owner classifies a counterparty once. The suggestion shown at
  confirmation is kept to measure how often suggestions are accepted unchanged.
  """
  use Ash.Resource,
    domain: Firmowid.Analysis,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Analysis.Services.CounterpartyCategories
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource
  alias Firmowid.Scope
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  require Resource

  postgres do
    table "analysis_counterparty_categories"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  code_interface do
    define :list, action: :read
    define :confirm
    define :forget, action: :destroy
    define :confirm_counterparties, args: [:categories]
    define :forget_counterparties, args: [:counterparties]
  end

  actions do
    defaults [:read]

    destroy :destroy do
      description "Undo a confirmation, so the counterparty's suggestion applies again."
      primary? true
      change RecalculateForecasts
    end

    create :confirm do
      description "Confirm or change the category of a counterparty's income or expenses."

      accept [
        :side,
        :counterparty_key,
        :counterparty_name,
        :category,
        :suggested_category,
        :suggestion_source
      ]

      upsert? true
      upsert_identity :unique_counterparty
      upsert_fields [:counterparty_name, :category, :updated_at]
      change RecalculateForecasts

      validate fn changeset, _context ->
        side = Ash.Changeset.get_attribute(changeset, :side)
        category = Ash.Changeset.get_attribute(changeset, :category)

        if category in IndustryTemplate.all_categories(side),
          do: :ok,
          else: {:error, field: :category, message: "is not a category of this side"}
      end
    end

    # The next two take a counterparty as the analysis shows it, by any of its names, and act on all
    # of them. Repeating either completes it, so neither needs a transaction.
    action :confirm_counterparties do
      description "Confirm the category of counterparties' income or expenses under every name they go by."

      argument :categories, {:array, :map} do
        allow_nil? false

        constraints min_length: 1,
                    items: [
                      fields: [
                        side: [
                          type: :atom,
                          constraints: [one_of: [:income, :expenses]],
                          allow_nil?: false
                        ],
                        counterparty_name: [type: :string, allow_nil?: false],
                        category: [
                          type: :atom,
                          constraints: [
                            one_of:
                              Enum.uniq(
                                IndustryTemplate.all_categories(:expenses) ++
                                  IndustryTemplate.all_categories(:income)
                              )
                          ],
                          allow_nil?: false
                        ]
                      ]
                    ]
      end

      run fn input, context ->
        CounterpartyCategories.confirm_all(input.arguments.categories, scope(context))
      end
    end

    action :forget_counterparties do
      description "Withdraw the confirmed category of counterparties, so the analysis suggests one again."

      argument :counterparties, {:array, :map} do
        allow_nil? false

        constraints min_length: 1,
                    items: [
                      fields: [
                        side: [
                          type: :atom,
                          constraints: [one_of: [:income, :expenses]],
                          allow_nil?: false
                        ],
                        counterparty_name: [type: :string, allow_nil?: false]
                      ]
                    ]
      end

      run fn input, context ->
        CounterpartyCategories.forget_all(input.arguments.counterparties, scope(context))
      end
    end
  end

  policies do
    # Confirmed categories decide the review and steer the classifier.
    bypass [
      {SystemActorRole, roles: [:analysis_classifier, :tax_forecaster]},
      action_type(:read)
    ] do
      authorize_if always()
    end

    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    # The dashboard shows categories to everyone who may read the year summary.
    policy action_type(:read) do
      authorize_if {AtLeastRole, role: :invoicing}
    end

    policy action_type([:create, :destroy]) do
      authorize_if {AtLeastRole, role: :accountant}
    end

    policy action([:confirm_counterparties, :forget_counterparties]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :side, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:income, :expenses]]

    attribute :counterparty_key, :string, allow_nil?: false, public?: true
    attribute :counterparty_name, :string, allow_nil?: false, public?: true
    attribute :category, :atom, allow_nil?: false, public?: true
    attribute :suggested_category, :atom, public?: true

    attribute :suggestion_source, :atom,
      public?: true,
      # Earlier keyword sources stay readable on rules confirmed before the classifier.
      constraints: [one_of: [:certain, :jev, :invoice_lines, :name, :learned, :default]]

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_counterparty, [:organization_id, :side, :counterparty_key]
  end

  defp scope(context), do: %Scope{actor: context.actor, tenant: context.tenant}
end
