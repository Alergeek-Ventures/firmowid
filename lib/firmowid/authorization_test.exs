defmodule Firmowid.AuthorizationTest do
  @moduledoc false
  # Lives at the app root, not next to one feature module: it inventories every
  # domain in config :firmowid, :ash_domains, so no single feature owns it.

  use ExUnit.Case, async: true

  alias Ash.Resource.Info

  # Resources with an organization_id attribute that are not attribute-multitenant
  # without global?, each with the reason the exception is sound. Keep this list
  # to the entries the test below proves still fail the rule, so it cannot go stale.
  @tenancy_exceptions %{
    Firmowid.Core.ApiKey =>
      "global? because a key is signed in before its organization is known; UsingApiKey is forbidden and create/read/destroy policies limit actors to their own keys or company admins",
    Firmowid.Core.McpFeedback =>
      "global? for tenantless MCP sends; the only policy is on :send (at least employee) and no policy reads it, the team reads the table without authorization",
    Firmowid.Core.OauthAuthorizationCode =>
      "global? because grants issued before the organization was chosen may have none; only the AshAuthenticationInteraction bypass reaches it",
    Firmowid.Core.OauthConsent =>
      "global? because grants issued before the organization was chosen may have none; read/list/set_read_only/disconnect are limited to the consent's own user_id (plus superuser list)",
    Firmowid.Core.OauthRefreshToken =>
      "global? because grants issued before the organization was chosen may have none; only the AshAuthenticationInteraction bypass reaches it",
    Firmowid.Core.ServiceAccount =>
      "global? because a key is signed in before its organization is known; UsingApiKey is forbidden and other actions require an admin of the account's organization",
    Firmowid.Guidance.Delivery =>
      "global? because the guidance dispatcher reads every organization's deliveries; only the cross_tenant_reader and guidance_mailer system actors have policies, no human actor reaches it",
    Firmowid.Ksef.Credential =>
      "no multitenancy: admin actions are gated by OrganizationAdmin on the record's organization_id, connection_status answers only for the actor's own organization, cross_tenant_reader reads statuses without secrets, and the secrets field policy allows only the org-bound ksef_session system actor and Oban",
    Firmowid.Ksef.OfflineCertificate =>
      "no multitenancy: actions set organization_id from the tenant, human actions are gated by OrganizationAdmin, renewal by the org-bound ksef_session system actor, the certificate field policy likewise"
  }

  defp all_resources do
    :firmowid
    |> Application.get_env(:ash_domains)
    |> Enum.flat_map(&Ash.Domain.Info.resources/1)
    |> Enum.reject(&Info.embedded?/1)
    |> Enum.uniq()
  end

  defp tenancy_violation?(resource) do
    :organization_id in Info.attribute_names(resource) and
      not (Info.multitenancy_strategy(resource) == :attribute and
             Info.multitenancy_attribute(resource) == :organization_id and
             not Info.multitenancy_global?(resource))
  end

  test "every non-embedded resource of every domain has the policy authorizer" do
    resources = all_resources()
    assert resources != []

    for resource <- resources do
      assert Ash.Policy.Authorizer in Info.authorizers(resource),
             "#{inspect(resource)} has no Ash.Policy.Authorizer"
    end
  end

  test "every resource with an organization_id is attribute-multitenant, or a reasoned exception" do
    resources = all_resources()

    for resource <- resources, tenancy_violation?(resource) do
      assert Map.has_key?(@tenancy_exceptions, resource),
             "#{inspect(resource)} has an organization_id but is not attribute-multitenant without global?; fix it or give the exception list a reason"
    end

    for {resource, reason} <- @tenancy_exceptions do
      assert reason != ""
      assert resource in resources, "#{inspect(resource)} is not a domain resource anymore"
      assert tenancy_violation?(resource), "#{inspect(resource)} no longer needs its exception"
    end
  end
end
