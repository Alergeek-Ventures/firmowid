defmodule Firmowid.Repo.Migrations.BackfillRevolutExchangeCodes do
  @moduledoc """
  Fills in the code of currency exchanges imported before `revolut_transaction_code` existed, so
  `Firmowid.Analysis.OwnAccounts` leaves them out of the costs and the income of past months too.

  An exchange is known by the end of its title, such as " · EUR → PLN · kurs 4.305", which
  `RevolutTransactionNormalizer` adds to entries with the code `EXCHANGE` and to no other.

  Ash generates only the changes of the schema, so this is written by hand.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE transactions AS transaction
    SET revolut_transaction_code = 'EXCHANGE'
    FROM bank_accounts AS account
    WHERE account.id = transaction.bank_account_id
      AND upper(btrim(account.institution_id)) LIKE 'REVOLUT\\_%'
      AND transaction.revolut_transaction_code IS NULL
      AND transaction.remittance_information_unstructured ~ ' · [A-Z]{3} → [A-Z]{3} · kurs [0-9]+([.][0-9]+)?$'
    """)
  end

  # A filled-in code looks like one a sync wrote, and it is true either way.
  def down, do: :ok
end
