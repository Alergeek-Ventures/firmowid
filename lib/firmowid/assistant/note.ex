defmodule Firmowid.Assistant.Note do
  # Notes are created only through their conversation and read through the domain's list.
  # credo:disable-for-this-file AshCredo.Check.Design.MissingCodeInterface
  @moduledoc """
  What the assistant remembers of the user's conversations, as a tree.

  Its leaves (`level` 0) are the notes: a lasting `arrangement` or preference, or an `activity`,
  a task done together with when and how. Once many of a kind stand side by side, the oldest get
  a common summary one level up (`Firmowid.Assistant.Condenser`), and summaries get summaries
  the same way. So the notes nothing summarizes yet, the `open?` ones, cover everything the user
  ever did in a size that grows only with the number of levels.

  A note disappears with its conversation, and a trigger in the database deletes every summary
  above a deleted note; what is left under them opens again and is summarized anew. Only the
  user reads their notes, never a superuser signed in as them.
  """
  use Ash.Resource,
    domain: Firmowid.Assistant,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Ash.Error.Changes.StaleRecord
  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Assistant.Conversation
  alias Firmowid.Checks.AtLeastRole

  postgres do
    table "assistant_notes"
    repo Firmowid.Repo

    references do
      reference :conversation, on_delete: :delete
      reference :user, on_delete: :delete
      reference :organization, on_delete: :delete
      reference :summary, on_delete: :nilify
    end

    custom_indexes do
      index [:conversation_id], all_tenants?: true
      index [:summary_id], all_tenants?: true
      index [:organization_id, :user_id, :last_at]
    end

    custom_statements do
      statement :assistant_notes_search_idx do
        up """
        CREATE INDEX assistant_notes_search_idx
        ON assistant_notes
        USING bm25 (id, text)
        WITH (key_field='id', text_fields='{
          "text": {"tokenizer": {"type": "ngram", "min_gram": 3, "max_gram": 4, "prefix_only": false}}
        }');
        """

        down "DROP INDEX IF EXISTS assistant_notes_search_idx;"
      end

      statement :delete_assistant_note_summary do
        up """
        CREATE FUNCTION delete_assistant_note_summary() RETURNS trigger LANGUAGE plpgsql AS $$
        BEGIN
          DELETE FROM assistant_notes WHERE id = OLD.summary_id;
          RETURN NULL;
        END;
        $$;
        """

        down "DROP FUNCTION IF EXISTS delete_assistant_note_summary();"
      end

      statement :assistant_notes_delete_summary do
        up """
        CREATE TRIGGER assistant_notes_delete_summary
        AFTER DELETE ON assistant_notes
        FOR EACH ROW WHEN (OLD.summary_id IS NOT NULL)
        EXECUTE FUNCTION delete_assistant_note_summary();
        """

        down "DROP TRIGGER IF EXISTS assistant_notes_delete_summary ON assistant_notes;"
      end
    end
  end

  code_interface do
    define :destroy
    define :summarize
    define :put_under, args: [:summary_id]
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      description "Saves a note through its conversation."
      primary? true
      accept [:text, :kind, :user_id, :first_at, :last_at]
    end

    create :summarize do
      description "Saves a summary of the notes, or of the summaries, one level below it."
      accept [:text, :kind, :level, :user_id, :first_at, :last_at]
      argument :summarized_ids, {:array, :uuid}, allow_nil?: false
      change Firmowid.Assistant.Changes.CoverSummarized
    end

    update :put_under do
      description "Puts an open note under its summary."
      argument :summary_id, :uuid, allow_nil?: false
      change filter(expr(is_nil(summary_id)))
      change atomic_update(:summary_id, expr(^arg(:summary_id)))
    end

    read :list do
      description """
      Lists the actor's notes and summaries, newest first. With a `query`, unpaginated results
      are sorted by relevance.
      """

      argument :user_id, :uuid
      argument :ids, {:array, :uuid}
      argument :level, :integer
      argument :kind, :atom, constraints: [one_of: [:arrangement, :activity]]
      argument :open?, :boolean
      argument :summary_id, :uuid
      argument :conversation_id, :uuid
      argument :from, :utc_datetime_usec
      argument :before, :utc_datetime_usec
      argument :query, :string, constraints: [max_length: 500]

      filter expr(is_nil(^arg(:user_id)) or user_id == ^arg(:user_id))
      filter expr(is_nil(^arg(:ids)) or id in ^arg(:ids))
      filter expr(is_nil(^arg(:level)) or level == ^arg(:level))
      filter expr(is_nil(^arg(:kind)) or kind == ^arg(:kind))
      filter expr(is_nil(^arg(:open?)) or is_nil(summary_id) == ^arg(:open?))
      filter expr(is_nil(^arg(:summary_id)) or summary_id == ^arg(:summary_id))
      filter expr(is_nil(^arg(:conversation_id)) or conversation_id == ^arg(:conversation_id))
      filter expr(is_nil(^arg(:from)) or last_at >= ^arg(:from))
      filter expr(is_nil(^arg(:before)) or first_at < ^arg(:before))

      prepare {Firmowid.Preparations.ParadeDBSearch, columns: [:text], operator: :disjunction}

      prepare build(sort: [last_at: :desc, id: :desc]) do
        where absent(:query)
      end

      pagination do
        required? false
        keyset? true
        default_limit 20
        max_page_size 100
      end
    end

    action :forget do
      description """
      Deletes the actor's notes for good. Nothing the actor's conversations said until now and
      no note holds yet becomes one either, or a deleted note could come back from them.
      """

      argument :ids, {:array, :uuid}, allow_nil?: false
      transaction? true
      run Firmowid.Assistant.Actions.Forget
    end
  end

  policies do
    policy action(:create) do
      description "Only a conversation's own action saves a note, through the relationship."
      authorize_if accessing_from(Conversation, :notes)
    end

    policy action([:summarize, :put_under]) do
      authorize_if AshObanInteraction
    end

    policy action([:read, :list, :destroy]) do
      authorize_if AshObanInteraction
      authorize_if relates_to_actor_via(:user)
    end

    policy action([:read, :list, :destroy, :forget]) do
      authorize_if AshObanInteraction
      forbid_if expr(not is_nil(^actor([:__metadata__, :token_claims, "impersonator_id"])))
      authorize_if {AtLeastRole, role: :employee}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  # Notes are never edited: a newer one replaces them, so only their creation time is meaningful.
  # credo:disable-for-next-line AshCredo.Check.Design.MissingTimestamps
  attributes do
    uuid_v7_primary_key :id
    attribute :text, :string, allow_nil?: false
    attribute :kind, :atom, allow_nil?: false, constraints: [one_of: [:arrangement, :activity]]
    attribute :level, :integer, allow_nil?: false, default: 0

    attribute :first_at, :utc_datetime_usec do
      allow_nil? false

      description "When the earliest conversation behind it happened; the same as `last_at` in a note."
    end

    attribute :last_at, :utc_datetime_usec, allow_nil?: false
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :conversation, Conversation do
      allow_nil? true
      description "Where a note comes from; a summary has none."
    end

    belongs_to :summary, __MODULE__, allow_nil?: true
    belongs_to :user, Firmowid.Core.User, allow_nil?: false
    belongs_to :organization, Firmowid.Core.Organization, allow_nil?: false
  end

  @doc """
  Passes `saved` on when a bulk action changed all the notes of `ids`. When it missed any, the
  user deleted it or another job changed it meanwhile, which is a `StaleRecord`.
  """
  @spec all_or_stale(Ash.BulkResult.t(), [Ash.UUID.t()], saved) :: {:ok, saved} | {:error, term()}
        when saved: Ash.Resource.Record.t()
  def all_or_stale(%{status: :success, records: changed}, ids, saved) do
    if Enum.count(changed) == Enum.count(ids),
      do: {:ok, saved},
      else: {:error, StaleRecord.exception(resource: __MODULE__, filter: %{id: ids})}
  end

  def all_or_stale(%{errors: errors}, _ids, _saved), do: {:error, errors}
end
