defmodule Firmowid.Analysis.Workers.AnnouncementEmailWorkerTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Analysis.Workers.AnnouncementEmailWorker
  alias Firmowid.Core
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.KsefTestHelpers
  alias Firmowid.Test.Support.AuthEmailHelpers

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    AuthEmailHelpers.drain_sent_emails()

    %{admin: admin, organization_id: organization_id}
  end

  test "emails the members who can open the Analysis once, and not the employees", %{
    admin: admin,
    organization_id: organization_id
  } do
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})
    invoicing = user_in_org_fixture(organization_id, %{role: :invoicing})
    employee = user_in_org_fixture(organization_id)
    sales_invoicing = user_in_org_fixture(organization_id, %{role: :sales_invoicing})
    AuthEmailHelpers.drain_sent_emails()

    assert :ok = perform_job(AnnouncementEmailWorker, %{organization_id: organization_id})

    sent = Enum.flat_map(sent(), &Enum.map(&1.to, fn {_name, address} -> address end))
    assert to_string(admin.email) in sent
    assert to_string(accountant.email) in sent
    assert to_string(invoicing.email) in sent
    refute to_string(employee.email) in sent
    refute to_string(sales_invoicing.email) in sent

    assert Core.get_organization!(organization_id, authorize?: false).analysis_email_sent_at

    assert :ok = perform_job(AnnouncementEmailWorker, %{organization_id: organization_id})
    assert sent() == []
  end

  test "leads a company without KSeF to connecting it", %{organization_id: organization_id} do
    assert :ok = perform_job(AnnouncementEmailWorker, %{organization_id: organization_id})

    assert [email] = sent()
    assert email.html_body =~ "/ustawienia/ksef"
    assert email.html_body =~ "Połącz bank"
  end

  test "leads a company with KSeF but without the bank to connecting the account", %{
    organization_id: organization_id
  } do
    connect_ksef(organization_id)

    assert :ok = perform_job(AnnouncementEmailWorker, %{organization_id: organization_id})

    assert [email] = sent()
    assert email.html_body =~ "/ustawienia/konta-bankowe"
    refute email.html_body =~ "/ustawienia/ksef"
  end

  test "sends nothing to a connected company with no figures yet, so it can get the email later",
       %{
         organization_id: organization_id
       } do
    connect_ksef(organization_id)

    bank_account_fixture_for_organization!(organization_id, %{
      gocardless_id: Ash.UUID.generate(),
      institution_id: "BANK",
      institution_name: "Bank"
    })

    assert :ok = perform_job(AnnouncementEmailWorker, %{organization_id: organization_id})

    assert sent() == []
    refute Core.get_organization!(organization_id, authorize?: false).analysis_email_sent_at
  end

  test "does nothing for a deleted organization" do
    assert :ok = perform_job(AnnouncementEmailWorker, %{organization_id: Ash.UUID.generate()})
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
