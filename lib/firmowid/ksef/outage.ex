defmodule Firmowid.Ksef.Outage do
  @moduledoc """
  What the Ministry of Finance has announced about KSeF failures and maintenance, and the last day
  to send an invoice because of it. Public facts: it reads no company's data and needs no account.
  """
  use Ash.Resource,
    domain: Firmowid.Ksef,
    authorizers: [Ash.Policy.Authorizer]

  actions do
    action :status, :map do
      description "Return the announced failures and maintenance of KSeF and the last day to send an invoice."
      allow_nil? false

      argument :issue_date, :date,
        description:
          "The issue date printed on the invoice that is not in KSeF yet. Leave it out when the user asks only whether KSeF is down."

      constraints fields: [
                    today: [type: :date, allow_nil?: false],
                    announced_now: [type: :string, allow_nil?: false],
                    announcements: [type: {:array, :map}, allow_nil?: false],
                    invoice: [type: :map],
                    caution: [type: :string, allow_nil?: false]
                  ]

      run Firmowid.Ksef.Actions.OutageStatus
    end
  end

  policies do
    policy action(:status) do
      description "Public information, also for people without an account (FirmowidMcp.Guest)"
      authorize_if always()
    end
  end
end
