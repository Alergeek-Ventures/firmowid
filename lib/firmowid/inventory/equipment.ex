defmodule Firmowid.Inventory.Equipment do
  @moduledoc """
  A piece of company equipment, such as a laptop, that an admin issues to
  members.

  Whoever holds it is its open assignment (`current_assignment`); without one
  it is available. Liquidated equipment keeps its history but is out of use. Admins manage equipment through the domain bypass; an
  employee reads only the equipment they hold now.
  """
  use Ash.Resource,
    domain: Firmowid.Inventory,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Inventory.EquipmentAssignment
  alias Firmowid.Resource

  require Resource

  @kinds [:laptop, :phone, :monitor, :other]

  postgres do
    table "equipment"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end

    custom_statements do
      statement :equipment_paradedb_search_idx do
        up """
        CREATE INDEX IF NOT EXISTS equipment_search_idx
        ON equipment
        USING bm25 (id, name, serial_number)
        WITH (key_field='id', text_fields='{
          "name": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 4, "prefix_only": false}},
          "serial_number": {"tokenizer": {"type": "ngram", "min_gram": 2, "max_gram": 4, "prefix_only": false}}
        }');
        """

        down """
        DROP INDEX IF EXISTS equipment_search_idx;
        """
      end
    end
  end

  actions do
    defaults [:read]

    read :get do
      description "Get one piece of equipment with its holder and its whole history."
      get? true

      prepare build(
                load: [
                  current_assignment: [member: [:display_name]],
                  assignments: [member: [:display_name]]
                ]
              )
    end

    read :list do
      description "List equipment in use by name with its current holder, optionally only the available or the issued, or the liquidated equipment, of some kinds or matching a search."

      argument :status, :atom do
        constraints one_of: [:available, :issued, :liquidated]
      end

      argument :kinds, {:array, :atom} do
        description "Only equipment of these kinds."
        constraints items: [one_of: @kinds]
      end

      argument :search, :string do
        description "Match the name or the serial number."
      end

      prepare build(sort: [name: :asc], load: [current_assignment: [member: [:display_name]]])

      prepare build(filter: expr(not is_nil(liquidated_on))) do
        where argument_equals(:status, :liquidated)
      end

      prepare build(filter: expr(is_nil(liquidated_on))) do
        where argument_does_not_equal(:status, :liquidated)
      end

      prepare build(filter: expr(not exists(assignments, is_nil(returned_on)))) do
        where argument_equals(:status, :available)
      end

      prepare build(filter: expr(exists(assignments, is_nil(returned_on)))) do
        where argument_equals(:status, :issued)
      end

      prepare build(filter: expr(kind in ^arg(:kinds))) do
        where present(:kinds)
      end

      prepare {Firmowid.Preparations.ParadeDBSearch, columns: ~w(name serial_number)a, argument: :search}
    end

    create :create do
      description "Add equipment to the inventory."
      accept [:name, :kind, :serial_number]
    end

    update :update do
      description "Change the name, kind or serial number of equipment that is not liquidated."
      primary? true
      accept [:name, :kind, :serial_number]

      validate absent(:liquidated_on)
    end

    update :liquidate do
      description "Take equipment that nobody holds out of use, noting the date and the reason."
      accept [:liquidated_on, :liquidation_note]
      require_attributes [:liquidated_on]
      # The validation queries the history of the equipment.
      require_atomic? false

      validate Firmowid.Inventory.Validations.EquipmentLiquidatable, before_action?: true

      validate compare(:liquidated_on, less_than_or_equal_to: &Firmowid.LocalDate.today/0),
        message: gettext_noop("cannot be in the future")
    end
  end

  # Writes are left to the domain's admin bypass.
  policies do
    policy action_type(:read) do
      authorize_if expr(
                     exists(
                       assignments,
                       is_nil(returned_on) and member_id == ^actor([:member, :id])
                     )
                   )
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      public? true
      allow_nil? false
      constraints min_length: 2, max_length: 100
    end

    attribute :kind, :atom do
      public? true
      allow_nil? false
      default :laptop
      constraints one_of: @kinds
    end

    attribute :serial_number, :string do
      public? true
      constraints max_length: 100
    end

    attribute :liquidated_on, :date, public?: true

    attribute :liquidation_note, :string do
      public? true
      constraints max_length: 500
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    has_many :assignments, EquipmentAssignment do
      sort issued_on: :desc, inserted_at: :desc
    end

    has_one :current_assignment, EquipmentAssignment do
      description "The assignment that is not returned yet; at most one exists."
      filter expr(is_nil(returned_on))
    end
  end

  identities do
    # Unique within the organization; equipment without a serial number does not collide.
    identity :unique_serial_number, [:serial_number] do
      message gettext_noop("is already used by other equipment")
    end
  end

  @doc "The kinds of equipment, in the order the form offers them."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds
end
