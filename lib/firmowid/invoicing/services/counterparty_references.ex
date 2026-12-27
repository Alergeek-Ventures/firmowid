defmodule Firmowid.Invoicing.Services.CounterpartyReferences do
  @moduledoc """
  Moves or clears the references to a counterparty that is merged into another or deleted.

  It writes the reference columns directly instead of running the update action of each resource:
  an issued invoice must keep everything else it states, and no validation of an old invoice may
  stop the merge. The caller authorizes the change and runs it in its transaction.
  """

  import Ecto.Query

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.Repo
  alias Firmowid.Timetracker.Project

  # Cycles before their occurrences, the order in which a cycle locks them.
  @resources [
    SalesInvoice,
    CostInvoice,
    ProFormaInvoice,
    RecurringInvoice,
    ExpectedInvoice,
    SalesInvoiceThirdParty,
    WizardState,
    Project
  ]

  @doc """
  Points everything that names the duplicate at the counterparty with `kept_id`. A form open during
  the merge still sends the duplicate; its invoice follows `Counterparty.current_id/1`.
  """
  @spec move(Counterparty.t(), Ash.UUID.t()) :: :ok
  def move(%Counterparty{id: id, organization_id: organization_id}, kept_id) do
    for resource <- @resources do
      resource
      |> where(organization_id: ^organization_id, counterparty_id: ^id)
      |> Repo.update_all(set: [counterparty_id: kept_id])
    end

    # Those merged into the duplicate before, so each names the counterparty that has its data.
    Counterparty
    |> where(organization_id: ^organization_id, merged_into_id: ^id)
    |> Repo.update_all(set: [merged_into_id: kept_id])

    move_relations(organization_id, id, kept_id)

    for table <- [
          "wizard_states",
          "pro_forma_invoices",
          "recurring_invoices",
          "expected_invoices"
        ],
        do: replace_in_parties(table, organization_id, id, %{counterparty_id: kept_id})

    :ok
  end

  # A relation the kept counterparty already has in the same role would be there twice, and one
  # between the two would make it its own third party.
  defp move_relations(organization_id, id, kept_id) do
    relations =
      from(r in CounterpartyThirdParty, where: r.organization_id == ^organization_id)

    relations
    |> where([r], r.buyer_id in ^[id, kept_id] and r.party_id in ^[id, kept_id])
    |> Repo.delete_all()

    for {end_field, other_field} <- [buyer_id: :party_id, party_id: :buyer_id] do
      repeated =
        relations
        |> where([r], field(r, ^end_field) == ^id)
        |> join(:inner, [r], k in CounterpartyThirdParty,
          on:
            k.organization_id == r.organization_id and field(k, ^end_field) == ^kept_id and
              field(k, ^other_field) == field(r, ^other_field) and k.role == r.role
        )

      # The wizard keeps suggesting a party that either of them had by default.
      default = repeated |> where([r], r.is_default) |> select([_r, k], k.id) |> Repo.all()
      relations |> where([r], r.id in ^default) |> Repo.update_all(set: [is_default: true])

      dropped = repeated |> select([r], r.id) |> Repo.all()
      relations |> where([r], r.id in ^dropped) |> Repo.delete_all()
    end

    relations |> where(buyer_id: ^id) |> Repo.update_all(set: [buyer_id: kept_id])
    relations |> where(party_id: ^id) |> Repo.update_all(set: [party_id: kept_id])
  end

  @doc """
  Turns a counterparty about to be deleted into typed data in the unfinished invoice wizards that
  chose it, as the database does for documents. An invoice of a missing counterparty is refused.
  """
  @spec clear(Counterparty.t()) :: :ok
  def clear(%Counterparty{id: id, organization_id: organization_id}) do
    wizards = where(WizardState, organization_id: ^organization_id)
    wizards |> where(counterparty_id: ^id) |> Repo.update_all(set: [counterparty_id: nil])

    replace_in_parties("wizard_states", organization_id, id, %{counterparty_id: nil})
    :ok
  end

  # Unfinished wizards, pro formas and expected invoices keep their third parties as an array of JSON objects.
  # sobelow_skip ["SQL.Query"]
  # The table is one of those the guard names; every value is a parameter.
  defp replace_in_parties(table, organization_id, id, replacement)
       when table in ["wizard_states", "pro_forma_invoices", "expected_invoices", "recurring_invoices"] do
    Repo.query!(
      """
      UPDATE #{table}
      SET third_parties = ARRAY(
        SELECT CASE WHEN party->>'counterparty_id' = $2::text THEN party || $3::jsonb ELSE party END
        FROM unnest(third_parties) WITH ORDINALITY AS parties(party, position)
        ORDER BY position
      )
      WHERE organization_id = $1
        AND EXISTS (SELECT 1 FROM unnest(third_parties) AS party WHERE party->>'counterparty_id' = $2::text)
      """,
      [Ecto.UUID.dump!(organization_id), id, replacement]
    )
  end
end
