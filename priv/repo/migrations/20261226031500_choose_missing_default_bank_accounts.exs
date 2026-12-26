defmodule Firmowid.Repo.Migrations.ChooseMissingDefaultBankAccounts do
  @moduledoc """
  The first bank account in a currency becomes the default one when it is created
  (`Firmowid.Finances.Changes.DefaultFirstInCurrency`). Organizations that got their accounts
  before that and never chose a default in a currency get the account they added first.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE bank_accounts
    SET is_default = true
    WHERE id IN (
      SELECT DISTINCT ON (account.organization_id, account.currency) account.id
      FROM bank_accounts AS account
      WHERE NOT EXISTS (
        SELECT 1 FROM bank_accounts AS chosen
        WHERE chosen.organization_id = account.organization_id
          AND chosen.currency = account.currency
          AND chosen.is_default
      )
      ORDER BY account.organization_id, account.currency, account.inserted_at, account.id
    )
    """)
  end

  # A default chosen here cannot be told from one a user chose.
  def down, do: :ok
end
