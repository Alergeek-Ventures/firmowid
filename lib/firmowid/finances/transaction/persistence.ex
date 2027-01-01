defmodule Firmowid.Finances.Transaction.Persistence do
  @moduledoc "PostgreSQL configuration for bank transactions."
  use Spark.Dsl.Fragment, of: Ash.Resource, data_layer: AshPostgres.DataLayer

  postgres do
    table "transactions"
    repo Firmowid.Repo

    references do
      # The transfer stays a salary of its month when the employee's account is deleted.
      reference :salary_user, on_delete: :nilify
      # The person is the membership, which outlives the account.
      reference :salary_member, match_tenant?: true, on_delete: {:nilify, [:salary_member_id]}
      # Only a cancelled trip can be deleted; its transfer then waits for matching again.
      reference :delegation, on_delete: :nilify
      # A refund whose overpaid transfer is gone waits for matching again.
      reference :refunded_transaction,
        match_tenant?: true,
        on_delete: {:nilify, [:refunded_transaction_id]},
        index?: true

      reference :bank_account, match_tenant?: true, on_delete: :delete
    end

    custom_indexes do
      # The target of references with `match_tenant?`.
      index [:id], unique: true, concurrently: true
    end

    custom_statements do
      statement :allow_pending_transaction_entity_tags do
        up "DROP TRIGGER transaction_entity_tag_taggable_trigger ON transaction_entity_tags;"

        down """
        CREATE TRIGGER transaction_entity_tag_taggable_trigger
        BEFORE INSERT ON transaction_entity_tags
        FOR EACH ROW EXECUTE FUNCTION check_transaction_entity_tag_taggable();
        """
      end
    end
  end
end
