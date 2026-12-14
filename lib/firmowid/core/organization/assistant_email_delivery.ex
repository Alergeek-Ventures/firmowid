defmodule Firmowid.Core.Organization.AssistantEmailDelivery do
  @moduledoc """
  When the email that shows the assistant to a company on the Free plan
  (`Firmowid.Billing.AssistantEmail`) went out to its admins, so that a retried or repeated
  delivery (`Firmowid.Billing.Workers.AssistantEmailWorker`) never sends it twice.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource

  actions do
    update :record_assistant_email do
      description "Record that the email showing the assistant went out to the admins."
      accept []
      change set_attribute(:assistant_email_sent_at, &DateTime.utc_now/0)
    end
  end

  attributes do
    attribute :assistant_email_sent_at, :utc_datetime_usec, public?: true
  end
end
