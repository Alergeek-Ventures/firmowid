defmodule Firmowid.Core.Organization.WelcomeEmailDelivery do
  @moduledoc """
  The welcome email (`Firmowid.Core.WelcomeEmail`) to the owner of a just created
  organization. `:create` schedules the `:send_welcome_email` trigger an hour ahead,
  so the email is worded for what the owner connected in that hour.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshOban]

  oban do
    triggers do
      trigger :send_welcome_email do
        action :send_welcome_email
        read_action :read
        where expr(is_nil(welcome_email_sent_at))
        scheduler_cron false
        max_attempts 3
        queue :default

        worker_module_name Firmowid.Core.Organization.Worker.SendWelcomeEmail
        scheduler_module_name Firmowid.Core.Organization.Scheduler.SendWelcomeEmail
      end
    end
  end

  actions do
    update :send_welcome_email do
      description "Email the owner the welcome email, worded for the KSeF and bank connections now."
      accept []
      require_atomic? false
      change Firmowid.Core.Changes.SendWelcomeEmail
    end
  end

  attributes do
    attribute :welcome_email_sent_at, :utc_datetime_usec, public?: true
  end
end
