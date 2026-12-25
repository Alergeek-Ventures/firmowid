defmodule Firmowid.Core.InboxSnooze do
  @moduledoc """
  An inbox item the company put aside: hidden for everyone in the organization
  until `until`, or for good when `until` is nil. Items are named by the inbox's
  item ids (`FirmowidWeb.Inbox.Utilities.Queue`), e.g. `bank-<account id>`, so
  an item comes back on its own once its time is up.
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged]

  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Core.InboxCosts
  alias Firmowid.Resource
  alias Firmowid.Scope

  require Resource

  postgres do
    table "inbox_snoozes"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    read :list do
      description "List the items put aside now: for good or until a moment still ahead."
      filter expr(is_nil(until) or until > now())
    end

    create :snooze do
      description "Put an inbox item aside for everyone in the organization, for some days or for good."
      accept [:item_id]
      upsert? true
      upsert_identity :unique_item
      upsert_fields [:until, :updated_at]

      argument :days, :integer,
        constraints: [min: 1],
        description: "How many days the item stays aside; nil puts it aside for good."

      change fn changeset, _context ->
        until =
          case Ash.Changeset.get_argument(changeset, :days) do
            nil -> nil
            days -> DateTime.shift(DateTime.utc_now(), day: days)
          end

        Ash.Changeset.force_change_attribute(changeset, :until, until)
      end
    end

    destroy :restore do
      description "Bring an item put aside back to the inbox."
    end

    action :list_overdue_costs, {:array, :map} do
      description "List the overdue costs the inbox shows, or those removed from it for good."

      constraints items: [
                    fields: [
                      ref: [
                        type: :string,
                        allow_nil?: false,
                        description: "Names the cost when you remove it from the inbox or restore it."
                      ],
                      cost_invoice_id: [type: :uuid, allow_nil?: false],
                      number: [type: :string, allow_nil?: false],
                      seller: [type: :string, allow_nil?: true],
                      amount: [type: :string, allow_nil?: false],
                      issue_date: [type: :date, allow_nil?: true],
                      due_date: [type: :date, allow_nil?: false],
                      arrived_overdue: [
                        type: :boolean,
                        allow_nil?: false,
                        description:
                          "The invoice reached Firmowid after its due date, mostly with a KSeF import, and is more than two weeks overdue."
                      ]
                    ]
                  ]

      argument :state, :atom,
        allow_nil?: false,
        default: :waiting,
        constraints: [one_of: [:waiting, :removed]],
        description: "waiting: in the inbox now. removed: removed from the inbox for good, so they can be restored."

      run fn %{arguments: %{state: state}}, context ->
        {:ok, InboxCosts.list(state, Scope.new!(context.actor, context.tenant))}
      end
    end

    action :remove_costs, :map do
      description "Remove overdue costs from the inbox for everyone in the organization, until restored."

      constraints fields: [
                    removed: [type: :integer, allow_nil?: false],
                    left_as_is: [
                      type: {:array, :string},
                      allow_nil?: false,
                      description: "Refs of costs that no longer waited in the inbox."
                    ],
                    reply: [
                      type: :string,
                      allow_nil?: false,
                      description: "What to tell the user now."
                    ]
                  ]

      argument :refs, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 1000, items: [min_length: 8, max_length: 8]],
        description: "The `ref` of each cost, from the list of overdue costs."

      # Required, as a model told only to explain first often proposes the removal without a word.
      argument :explanation, :string,
        allow_nil?: false,
        constraints: [max_length: 1500],
        description:
          "Your message to the user, shown above the list they approve; write it nowhere else. In the user's language, " <>
            "at most four short sentences in two paragraphs. First: how many costs these are, from which period, where " <>
            "they came from, and that Firmowid found no transfers for them, though they may have been paid earlier, in " <>
            "cash or from another account. Then: that you propose to remove them from the inbox, and that if any is " <>
            "still to be paid, they should reject the plan and tell you which. The list itself says what the removal " <>
            "does, so do not repeat it. Never say that they are paid or that they look unpaid: you do not know it."

      run fn %{arguments: %{refs: refs}}, context ->
        # Given the counts alone, a model at times repeats its proposal as if nothing had happened.
        reply =
          "The user approved the plan and it is done. Say in one sentence how many costs left the inbox and that " <>
            "you can bring them back. Do not repeat your explanation or the proposal."

        result = InboxCosts.remove(refs, Scope.new!(context.actor, context.tenant))
        {:ok, Map.put(result, :reply, reply)}
      end
    end

    action :restore_costs, :map do
      description "Bring overdue costs removed from the inbox for good back to it."

      constraints fields: [
                    restored: [type: :integer, allow_nil?: false],
                    left_as_is: [
                      type: {:array, :string},
                      allow_nil?: false,
                      description: "Refs of costs that were not removed for good."
                    ]
                  ]

      argument :refs, {:array, :string},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 1000, items: [min_length: 8, max_length: 8]],
        description: "The `ref` of each cost, from the list of overdue costs."

      run fn %{arguments: %{refs: refs}}, context ->
        {:ok, InboxCosts.restore(refs, Scope.new!(context.actor, context.tenant))}
      end
    end
  end

  policies do
    # Whoever sees an inbox item may put it aside for the company, and bring it back.
    policy always() do
      authorize_if {AtLeastRole, role: :employee}
    end

    # The company's costs are in the inbox of accountants and admins.
    policy action([:list_overdue_costs, :remove_costs, :restore_costs]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :item_id, :string,
      allow_nil?: false,
      public?: true,
      description: "The inbox item's id, as `FirmowidWeb.Inbox.Utilities.Queue` builds it."

    attribute :until, :utc_datetime_usec,
      public?: true,
      description: "When the item comes back to the inbox; nil keeps it aside for good."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_item, [:item_id]
  end
end
