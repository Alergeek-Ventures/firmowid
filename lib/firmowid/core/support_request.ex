defmodule Firmowid.Core.SupportRequest do
  @moduledoc """
  A message a member sends the Firmowid team from the help form.

  It is not stored here: it becomes an email ticket in PostHog Support (see
  `Firmowid.Core.Services.PosthogSupportClient`), so the team replies from the PostHog
  inbox and the member gets the reply by email. The ticket's private note tells the
  team who wrote, from which organization and screen, and what the browser reported.
  """

  use Ash.Resource,
    domain: Firmowid.Core,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Core.SupportRequest.Actions.Send

  @categories [:bug, :idea, :question]

  resource do
    require_primary_key? false
  end

  actions do
    action :send, :integer do
      description "Send a message to the Firmowid team and return the number of its ticket."

      argument :message, :string, allow_nil?: false, constraints: [max_length: 4000]
      argument :category, :atom, allow_nil?: false, constraints: [one_of: @categories]

      argument :page, :map do
        description "The screen the member wrote from: `path`, `view` and `live_action`."
        allow_nil? false
      end

      argument :browser, :map do
        description "What the browser reported about itself, as text values keyed by name."
        default %{}
      end

      run Send
    end
  end

  policies do
    policy action(:send) do
      authorize_if {AtLeastRole, role: :employee}
    end
  end

  @doc "Returns the categories a member files a message under."
  @spec categories() :: [atom()]
  def categories, do: @categories
end
