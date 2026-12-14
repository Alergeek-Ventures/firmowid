defmodule Firmowid.Core.Organization.AnalysisEmailDelivery do
  @moduledoc """
  When the email that introduces the Analysis (`Firmowid.Analysis.AnnouncementEmail`)
  went out to the organization's members, so that a retried or repeated delivery
  (`Firmowid.Analysis.Workers.AnnouncementEmailWorker`) never sends it twice.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource

  actions do
    update :record_analysis_email do
      description "Record that the email introducing the Analysis went out to the members."
      accept []
      change set_attribute(:analysis_email_sent_at, &DateTime.utc_now/0)
    end
  end

  attributes do
    attribute :analysis_email_sent_at, :utc_datetime_usec, public?: true
  end
end
