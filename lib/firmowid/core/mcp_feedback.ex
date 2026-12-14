defmodule Firmowid.Core.McpFeedback do
  @moduledoc """
  A report an AI client connected over MCP sends the Firmowid team about Firmowid's tools:
  one that failed, returned something wrong or unclear, or is missing. The `send_feedback`
  tool (`Firmowid.AiTools.mcp/0`) writes it; no one replies.

  It stays in this database rather than going to analytics with the tool calls
  (`FirmowidMcp.Telemetry`), because the model writes it freely and can quote the
  company's invoices or counterparties. No policy reads it: the team reads it without
  authorization, across companies.
  """

  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.AtLeastRole

  postgres do
    table "mcp_feedback"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :user, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :send do
      description "Tell the Firmowid team about a problem with Firmowid's tools."
      accept [:message, :tool]

      change relate_actor(:user)

      # The client app the MCP router recognised from the OAuth client.
      change fn changeset, _context ->
        Ash.Changeset.force_change_attribute(changeset, :client, changeset.context[:mcp_client])
      end
    end
  end

  policies do
    # Whoever may connect an AI client may report a problem with its tools.
    policy action(:send) do
      authorize_if {AtLeastRole, role: :employee}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
    global? true
  end

  # AshAi returns the public attributes to the client, which gets back only what it sent: OpenAI's
  # app guidelines keep identifiers and timestamps out of tool results.
  attributes do
    uuid_v7_primary_key :id, public?: false

    attribute :message, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 2000],
      description: "What went wrong or is missing, in a few sentences."

    attribute :tool, :string,
      public?: true,
      constraints: [max_length: 100],
      description: "The name of the Firmowid tool the report is about, if it is about one."

    attribute :client, :atom,
      allow_nil?: false,
      constraints: [one_of: [:chatgpt, :claude, :mcp]],
      description: "The AI client app, as `FirmowidWeb.Auth.Components.ClientLogo.app/1` recognises it."

    create_timestamp :inserted_at, type: :utc_datetime
    update_timestamp :updated_at, type: :utc_datetime
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :user, Firmowid.Core.User do
      allow_nil? false
    end
  end
end
