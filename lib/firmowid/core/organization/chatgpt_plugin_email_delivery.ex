defmodule Firmowid.Core.Organization.ChatgptPluginEmailDelivery do
  @moduledoc """
  When the email about the Firmowid plugin in ChatGPT (`Firmowid.Core.ChatgptPluginEmail`)
  went out to the organization's members, so that a retried or repeated delivery
  (`Firmowid.Core.Workers.ChatgptPluginEmailWorker`) never sends it twice.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource

  actions do
    update :record_chatgpt_plugin_email do
      description "Record that the email about the ChatGPT plugin went out to the members."
      accept []
      change set_attribute(:chatgpt_plugin_email_sent_at, &DateTime.utc_now/0)
    end
  end

  attributes do
    attribute :chatgpt_plugin_email_sent_at, :utc_datetime_usec, public?: true
  end
end
