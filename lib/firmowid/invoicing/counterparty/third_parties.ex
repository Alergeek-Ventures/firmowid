defmodule Firmowid.Invoicing.Counterparty.ThirdParties do
  @moduledoc """
  What makes a counterparty a third party of invoices (FA(3) `Podmiot3`): the internal ID
  (`IDWew`) of a unit without its own NIP, such as a school or a branch, and the roles it
  takes on a buyer's invoices.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.CounterpartyThirdParty

  attributes do
    attribute :internal_id, :string,
      public?: true,
      description:
        "Internal ID of a unit within a Polish company or municipality, such as a school or a branch " <>
          "(FA(3) IDWew): its NIP, a dash and five digits. A third party of an invoice with it gets the invoice in KSeF."
  end

  relationships do
    has_many :third_parties, CounterpartyThirdParty do
      public? true
      destination_attribute :buyer_id
      description "The counterparties taking part in this buyer's invoices."
    end

    has_many :third_party_of, CounterpartyThirdParty do
      public? true
      destination_attribute :party_id
      description "The buyers whose invoices this counterparty takes part in."
    end
  end

  identities do
    identity :unique_internal_id_per_org, [:internal_id, :organization_id],
      nils_distinct?: true,
      message: gettext_noop("a counterparty with this internal ID already exists")
  end
end
