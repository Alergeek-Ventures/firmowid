defmodule Firmowid.Analysis.EntryCategory do
  @moduledoc """
  Category the classifier chose for one analysis entry from its description,
  with the classifier's probability that it is right and its probability of
  each category it could choose, which tells how close the other options were.

  Certain signals (salaries, ZUS and tax payments) and the owner's counterparty categories
  take precedence over it, so it only fills in what they leave open.
  """
  use Ash.Resource,
    domain: Firmowid.Analysis,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Analysis.Validations.OwnEntry
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  require Resource

  postgres do
    table "analysis_entry_categories"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  code_interface do
    define :list, action: :read
    define :assign
  end

  actions do
    defaults [:read]

    create :assign do
      description "Store the category the classifier chose for an entry."
      accept [:entity_type, :resource_id, :category, :probability, :probabilities]

      upsert? true
      upsert_identity :unique_entry
      upsert_fields [:category, :probability, :probabilities, :updated_at]
      change RecalculateForecasts

      validate OwnEntry, only_when_valid?: true, where: present([:entity_type, :resource_id])

      validate fn changeset, _context ->
        category = Ash.Changeset.get_attribute(changeset, :category)

        if category in (IndustryTemplate.all_categories(:expenses) ++
                          IndustryTemplate.all_categories(:income)),
           do: :ok,
           else: {:error, field: :category, message: "is not a template category"}
      end
    end
  end

  policies do
    bypass [{SystemActorRole, roles: [:analysis_classifier]}, action([:read, :assign])] do
      authorize_if always()
    end

    # The tax forecast categorizes skipped transfers to tell which of them are costs.
    bypass [{SystemActorRole, roles: [:tax_forecaster]}, action_type(:read)] do
      authorize_if always()
    end

    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    # The dashboard shows categories to everyone who may read the year summary.
    policy action_type(:read) do
      authorize_if {AtLeastRole, role: :invoicing}
    end

    policy action_type(:create) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :entity_type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:sales_invoice, :cost_invoice, :transaction]]

    attribute :resource_id, :uuid, allow_nil?: false, public?: true
    attribute :category, :atom, allow_nil?: false, public?: true

    attribute :probability, :float,
      allow_nil?: false,
      public?: true,
      constraints: [min: 0]

    attribute :probabilities, :map,
      allow_nil?: false,
      public?: true,
      description: "The classifier's probability of each category it could choose, by category name."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_entry, [:organization_id, :entity_type, :resource_id]
  end
end
