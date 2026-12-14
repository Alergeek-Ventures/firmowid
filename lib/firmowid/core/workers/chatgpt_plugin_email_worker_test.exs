defmodule Firmowid.Core.Workers.ChatgptPluginEmailWorkerTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Core
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.Workers.ChatgptPluginEmailWorker
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.KsefTestHelpers
  alias Firmowid.Test.Support.AuthEmailHelpers

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    AuthEmailHelpers.drain_sent_emails()

    %{admin: admin, organization_id: organization_id}
  end

  test "emails the members who see invoices once, but not employees nor who has ChatGPT", %{
    admin: admin,
    organization_id: organization_id
  } do
    connect_ksef(organization_id)
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})
    invoicing = user_in_org_fixture(organization_id, %{role: :invoicing})
    employee = user_in_org_fixture(organization_id)
    connect_chatgpt(invoicing, organization_id)
    AuthEmailHelpers.drain_sent_emails()

    assert :ok = perform_job(ChatgptPluginEmailWorker, %{organization_id: organization_id})

    sent = Enum.flat_map(sent(), &Enum.map(&1.to, fn {_name, address} -> address end))
    assert Enum.sort(sent) == Enum.sort([to_string(admin.email), to_string(accountant.email)])
    refute to_string(employee.email) in sent

    assert Core.get_organization!(organization_id, authorize?: false).chatgpt_plugin_email_sent_at

    assert :ok = perform_job(ChatgptPluginEmailWorker, %{organization_id: organization_id})
    assert sent() == []
  end

  test "sends nothing to a company without KSeF, so it can get the email later", %{
    organization_id: organization_id
  } do
    assert :ok = perform_job(ChatgptPluginEmailWorker, %{organization_id: organization_id})

    assert sent() == []
    refute Core.get_organization!(organization_id, authorize?: false).chatgpt_plugin_email_sent_at
  end

  test "records a company whose members all have ChatGPT, without an email", %{
    admin: admin,
    organization_id: organization_id
  } do
    connect_ksef(organization_id)
    connect_chatgpt(admin, organization_id)

    assert :ok = perform_job(ChatgptPluginEmailWorker, %{organization_id: organization_id})

    assert sent() == []
    assert Core.get_organization!(organization_id, authorize?: false).chatgpt_plugin_email_sent_at
  end

  test "sends from the first day, on working days except the 27th and 28th" do
    refute ChatgptPluginEmailWorker.sending_day?(~D[2027-01-06])
    assert ChatgptPluginEmailWorker.sending_day?(~D[2027-01-07])
    refute ChatgptPluginEmailWorker.sending_day?(~D[2027-01-27])
    refute ChatgptPluginEmailWorker.sending_day?(~D[2027-01-28])
    assert ChatgptPluginEmailWorker.sending_day?(~D[2027-01-29])
  end

  test "queues companies a week old, not new ones nor those just emailed about the Analysis", %{
    organization_id: organization_id
  } do
    today = ~D[2027-02-10]
    week_ago = ~U[2027-02-02 12:00:00Z]

    older = admin_fixture().member.organization_id
    after_analysis = admin_fixture().member.organization_id

    for id <- [organization_id, older, after_analysis] do
      id
      |> Core.get_organization!(authorize?: false)
      |> Ash.Seed.update!(%{inserted_at: week_ago})
    end

    after_analysis
    |> Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{analysis_email_sent_at: ~U[2027-02-09 10:00:00Z]})

    new = admin_fixture().member.organization_id

    new
    |> Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{inserted_at: ~U[2027-02-08 12:00:00Z]})

    queued =
      Oban.Testing.with_testing_mode(:manual, fn ->
        assert :ok = ChatgptPluginEmailWorker.dispatch(today)
        Enum.map(all_enqueued(worker: ChatgptPluginEmailWorker), & &1.args["organization_id"])
      end)

    assert organization_id in queued
    assert older in queued
    refute after_analysis in queued
    refute new in queued
  end

  test "queues nothing on a day the email does not go out" do
    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok = ChatgptPluginEmailWorker.dispatch(~D[2027-01-28])
      assert all_enqueued(worker: ChatgptPluginEmailWorker) == []
    end)
  end

  test "does nothing for a deleted organization" do
    assert :ok = perform_job(ChatgptPluginEmailWorker, %{organization_id: Ash.UUID.generate()})
    assert sent() == []
  end

  defp connect_ksef(organization_id) do
    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :token,
      credentials: "token-#{System.unique_integer([:positive])}"
    })

    Cachex.put(:ksef, {:access_token, organization_id}, KsefTestHelpers.jwt(3_600))
  end

  defp connect_chatgpt(user, organization_id) do
    client =
      Ash.Seed.seed!(OauthClient, %{
        client_name: "ChatGPT",
        redirect_uris: ["https://chatgpt.com/connector/oauth/callback"],
        cimd_url: "https://chatgpt.com/oauth/#{System.unique_integer([:positive])}/client.json"
      })

    Ash.Seed.seed!(OauthConsent, %{
      user_id: user.id,
      client_id: client.id,
      organization_id: organization_id,
      scope: "mcp",
      granted_at: DateTime.utc_now()
    })
  end

  # The emails sent so far, one by one or in a batch.
  defp sent(emails \\ []) do
    receive do
      {:emails, batch} -> sent(emails ++ batch)
      {:email, email} -> sent(emails ++ [email])
    after
      0 -> emails
    end
  end
end
