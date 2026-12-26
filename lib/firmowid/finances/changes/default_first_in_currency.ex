defmodule Firmowid.Finances.Changes.DefaultFirstInCurrency do
  @moduledoc """
  Makes the organization's first bank account in a currency the default one for it, so invoices
  in that currency get its number without a visit to the settings.

  A later account never changes the choice, also when nobody has made one or the default account
  was deleted. An upsert of an existing account finds that account itself, so it changes nothing
  either.

  The organization's accounts are created one at a time until the transaction ends: of two first
  accounts added at once, the second sees the first instead of breaking the unique index of
  defaults. The lock covers all currencies, because one bank connection creates accounts in
  several of them in whatever order the bank lists them.
  """
  use Ash.Resource.Change

  alias Firmowid.Repo

  require Ash.Query

  @doc "Decides inside the transaction, under the lock."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      currency = Ash.Changeset.get_attribute(changeset, :currency)

      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "bank_account_creation:#{context.tenant}"
      ])

      changeset.resource
      |> Ash.Query.filter(currency == ^currency)
      |> Ash.exists(Ash.Context.to_opts(context))
      |> case do
        {:ok, true} -> changeset
        {:ok, false} -> Ash.Changeset.force_change_attribute(changeset, :is_default, true)
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end
end
