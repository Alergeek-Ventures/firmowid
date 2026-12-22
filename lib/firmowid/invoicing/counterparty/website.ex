defmodule Firmowid.Invoicing.Counterparty.Website do
  @moduledoc """
  The website found for a company counterparty by `CounterpartyWebsiteWorker`.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource

  actions do
    update :record_website do
      description "Record the website found for a company counterparty."
      accept [:website_domain, :website_checked_at]
    end
  end

  attributes do
    attribute :website_domain, :string,
      public?: true,
      description: "Domain of the company's own website, nil when none was found."

    attribute :website_checked_at, :utc_datetime_usec,
      public?: true,
      description: "When the website was last looked up, nil when it is still to be done."
  end
end
