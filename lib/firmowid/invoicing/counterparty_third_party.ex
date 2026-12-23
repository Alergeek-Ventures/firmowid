defmodule Firmowid.Invoicing.CounterpartyThirdParty do
  @moduledoc """
  A counterparty that takes part in a buyer's invoices as a third party (FA(3) `Podmiot3`) in a
  role, such as a municipality's school as a local government unit or a company's branch as a
  recipient.

  A buyer may have many parties and a party may belong to many buyers. The invoice wizard suggests
  them once the buyer is chosen, a default party (`is_default`) right under the buyer, and adds
  none on its own. Roles are those an issued invoice offers (`ThirdPartyRole.issuable/0`).
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.Actions.EditListedFields
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Invoicing.Validations.ValidateOwnCounterparties
  alias Firmowid.Resource

  require Resource

  @fields [:role, :role_description, :share, :is_default]

  postgres do
    table "counterparty_third_parties"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :buyer, on_delete: :delete
      reference :party, on_delete: :delete
    end

    custom_indexes do
      index [:party_id]
    end
  end

  code_interface do
    define :read, action: :read
    define :list, action: :list
    define :edit, args: [:id, :changes]
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      description "List the third parties of a buyer, or the buyers a counterparty is a third party of."

      argument :buyer_id, :uuid_v7, description: "Only the parties of this buyer."

      argument :party_id, :uuid_v7, description: "Only the buyers this counterparty is a party of."

      argument :is_default, :boolean,
        description: "Only the parties suggested for every new invoice of the buyer, or only the others."

      prepare build(filter: expr(buyer_id == ^arg(:buyer_id))), where: present(:buyer_id)
      prepare build(filter: expr(party_id == ^arg(:party_id))), where: present(:party_id)
      prepare build(filter: expr(is_default == ^arg(:is_default))), where: present(:is_default)
      prepare build(sort: [inserted_at: :asc])
    end

    create :create do
      description "Make a counterparty a third party of a buyer's invoices."
      primary? true
      accept [:buyer_id, :party_id | @fields]

      # A tool call sends null for what it leaves out, which the attribute's default does not replace.
      change set_attribute(:is_default, false), where: absent(:is_default)
      validate {ValidateOwnCounterparties, fields: [:buyer_id, :party_id]}
    end

    update :update do
      description "Change the role of a buyer's third party or whether new invoices get it."
      primary? true
      accept @fields
    end

    action :edit do
      description "Change the listed fields of a buyer's third party and leave the others."
      argument :id, :uuid_v7, allow_nil?: false

      argument :changes, {:array, :map} do
        allow_nil? false

        description "One entry per field that changes: its new value as text, or null to clear it."

        constraints min_length: 1,
                    items: [
                      fields: [
                        field: [type: :atom, constraints: [one_of: @fields], allow_nil?: false],
                        value: [type: :string]
                      ]
                    ]
      end

      run EditListedFields
    end
  end

  policies do
    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end

    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action_type(:read)
    end

    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    policy [action_type(:read), {AtLeastRole, role: :invoicing}] do
      authorize_if always()
    end

    # Those who issue invoices keep their buyers' parties, removing them too: a relation only
    # suggests a party for new invoices, which state their own copy.
    policy {ActorRole, role: :sales_invoicing} do
      authorize_if always()
    end

    policy [action_type([:create, :update, :destroy]), {AtLeastRole, role: :accountant}] do
      authorize_if always()
    end

    policy [action(:edit), {AtLeastRole, role: :accountant}] do
      authorize_if always()
    end
  end

  changes do
    # The fields of other roles, which a form may still send.
    change set_attribute(:role_description, nil), where: [negate(attribute_equals(:role, :other))]
    change set_attribute(:share, nil), where: [negate(attribute_equals(:role, :co_buyer))]
  end

  validations do
    validate attribute_in(:role, ThirdPartyRole.issuable()),
      message: gettext_noop("Choose one of the roles the invoice offers.")

    validate present(:role_description),
      where: attribute_equals(:role, :other),
      message: gettext_noop("Describe the role in at most 256 characters.")

    validate compare(:share, greater_than: 0, less_than: 100),
      where: present(:share),
      message: gettext_noop("Enter a share above 0 and below 100 percent with at most 6 decimal places.")

    validate fn changeset, _context ->
               if Ash.Changeset.get_attribute(changeset, :buyer_id) ==
                    Ash.Changeset.get_attribute(changeset, :party_id),
                  do: {:error, field: :party_id, message: gettext_noop("Choose a counterparty other than the buyer.")},
                  else: :ok
             end,
             on: [:create]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :role, ThirdPartyRole, allow_nil?: false, public?: true

    attribute :role_description, :string,
      public?: true,
      constraints: [max_length: 256, trim?: true]

    attribute :share, :decimal, public?: true

    attribute :is_default, :boolean,
      allow_nil?: false,
      public?: true,
      default: false,
      description: "Whether the party is suggested for every new invoice of the buyer."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :buyer, Counterparty do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    belongs_to :party, Counterparty do
      allow_nil? false
      public? true
      attribute_writable? true
    end
  end

  identities do
    identity :unique_role_per_buyer, [:buyer_id, :party_id, :role],
      message: gettext_noop("The counterparty already has this role on the buyer's invoices.")
  end
end
