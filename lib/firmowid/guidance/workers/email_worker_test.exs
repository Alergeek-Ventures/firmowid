defmodule Firmowid.Guidance.Workers.EmailWorkerTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Core
  alias Firmowid.Core.OauthClient
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Finances.Transaction
  alias Firmowid.Guidance
  alias Firmowid.Guidance.Workers.EmailWorker
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.KsefTestHelpers
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Test.Support.AuthEmailHelpers
  alias FirmowidWeb.Inbox.Utilities.Queue.Books
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    AuthEmailHelpers.drain_sent_emails()

    %{admin: admin, organization_id: organization_id}
  end

  test "sends an email once, to the members of its audience who did not turn it off, and records it",
       %{
         admin: admin,
         organization_id: organization_id
       } do
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})
    invoicing = user_in_org_fixture(organization_id, %{role: :invoicing})
    employee = user_in_org_fixture(organization_id)
    sales_invoicing = user_in_org_fixture(organization_id, %{role: :sales_invoicing})
    opted_out = user_in_org_fixture(organization_id, %{role: :accountant})

    Core.set_user_guidance_emails!(opted_out, false, scope: %Scope{actor: opted_out, tenant: organization_id})

    AuthEmailHelpers.drain_sent_emails()

    assert :ok =
             perform_job(EmailWorker, %{organization_id: organization_id, emails: ["analysis"]})

    sent = recipients(sent())
    assert to_string(admin.email) in sent
    assert to_string(accountant.email) in sent
    assert to_string(invoicing.email) in sent
    refute to_string(employee.email) in sent
    refute to_string(sales_invoicing.email) in sent
    refute to_string(opted_out.email) in sent

    assert [%{email: :analysis, outcome: :sent, variant: :connect_ksef}] =
             deliveries(organization_id)

    assert :ok =
             perform_job(EmailWorker, %{organization_id: organization_id, emails: ["analysis"]})

    assert sent() == []
  end

  test "the welcome email goes to the admins only", %{
    admin: admin,
    organization_id: organization_id
  } do
    user_in_org_fixture(organization_id, %{role: :accountant})
    AuthEmailHelpers.drain_sent_emails()

    assert :ok =
             perform_job(EmailWorker, %{organization_id: organization_id, emails: ["welcome"]})

    assert recipients(sent()) == [to_string(admin.email)]

    assert [%{email: :welcome, outcome: :sent, variant: :nothing_connected}] =
             deliveries(organization_id)
  end

  test "the Analysis email leads a company with KSeF but without the bank to connecting the account",
       %{
         organization_id: organization_id
       } do
    connect_ksef(organization_id)

    assert :ok =
             perform_job(EmailWorker, %{organization_id: organization_id, emails: ["analysis"]})

    assert [email] = sent()
    assert email.html_body =~ "/ustawienia/konta-bankowe"
    refute email.html_body =~ "/ustawienia/ksef"
  end

  test "the Analysis email shows a connected company without figures the example", %{
    organization_id: organization_id
  } do
    connect_ksef(organization_id)

    bank_account_fixture_for_organization!(organization_id, %{
      gocardless_id: Ash.UUID.generate(),
      institution_id: "BANK",
      institution_name: "Bank"
    })

    assert :ok =
             perform_job(EmailWorker, %{organization_id: organization_id, emails: ["analysis"]})

    assert [email] = sent()
    assert email.html_body =~ "gdy zamknie się pierwszy miesiąc"
    assert [%{variant: :first_month}] = deliveries(organization_id)
  end

  test "the email about closing the month shows each member the items they see in the inbox, in their language",
       %{admin: admin, organization_id: organization_id} do
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})
    user_in_org_fixture(organization_id, %{role: :invoicing})

    Core.set_user_locale!(accountant, :uk, scope: %Scope{actor: accountant, tenant: organization_id})

    connect_ksef(organization_id)

    account =
      bank_account_fixture_for_organization!(organization_id, %{
        gocardless_id: Ash.UUID.generate(),
        institution_id: "BANK",
        institution_name: "Bank"
      })

    # Paid by card to a company abroad, whose invoice does not come from KSeF on its own.
    month = Item.closing_month(LocalDate.today())

    # The older one still waits in the inbox, but the email is about the closed month alone.
    for {name, date} <- [{"Acme Cloud", month}, {"Acme Hosting", Date.shift(month, month: -2)}] do
      Ash.Seed.seed!(Transaction, %{
        transaction_id: "TX-#{name}",
        internal_transaction_id: "INT-#{name}",
        amount: Money.new!("EUR", "-49.00"),
        creditor_name: name,
        booking_date: date,
        value_date: date,
        bank_account_id: account.id,
        organization_id: organization_id
      })
    end

    admin_scope = Scope.new!(admin, organization_id)

    assert ["Acme Cloud", "Acme Hosting"] =
             for(
               %{id: "missing-invoice-" <> _id, person: name} <-
                 Books.items(admin_scope, LocalDate.today()),
               do: name
             )

    # Only admins see Stripe payments.
    Ash.Seed.seed!(StripePayment, %{
      payment_intent_id: "pi_month_close",
      status: :untaxed,
      amount: Decimal.new("123.00"),
      currency: "PLN",
      paid_at: DateTime.utc_now(),
      organization_id: organization_id
    })

    AuthEmailHelpers.drain_sent_emails()

    assert :ok =
             perform_job(EmailWorker, %{
               organization_id: organization_id,
               emails: ["month_close_introduction", "month_close_reminder"]
             })

    emails = Map.new(sent(), &{&1.to |> hd() |> elem(1), &1})

    assert Enum.sort(Map.keys(emails)) ==
             Enum.sort([to_string(admin.email), to_string(accountant.email)])

    assert emails[to_string(admin.email)].html_body =~ "Zapłacono"
    assert emails[to_string(accountant.email)].html_body =~ "Сплачено"
    assert emails[to_string(admin.email)].text_body =~ "Stripe"
    refute emails[to_string(accountant.email)].text_body =~ "Stripe"

    assert emails[to_string(admin.email)].text_body =~ "1 przelew bez faktury"

    for {_address, email} <- emails do
      assert email.html_body =~ "Acme Cloud"
      refute email.html_body =~ "Acme Hosting"
      refute email.subject =~ "Acme Cloud"
    end

    assert [%{email: :month_close_introduction, variant: :items}] = deliveries(organization_id)
  end

  test "ChatGPT goes without KSeF, only to the members who have not connected ChatGPT yet",
       %{admin: admin, organization_id: organization_id} do
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})
    connect_chatgpt(admin, organization_id)
    AuthEmailHelpers.drain_sent_emails()

    assert :ok =
             perform_job(EmailWorker, %{
               organization_id: organization_id,
               emails: ["chatgpt", "analysis"]
             })

    assert recipients(sent()) == [to_string(accountant.email)]
    assert [%{email: :chatgpt, variant: :plugin}] = deliveries(organization_id)
  end

  test "the assistant email tells a Free company in its welcome period the questions of both periods",
       %{
         admin: admin,
         organization_id: organization_id
       } do
    assert :ok =
             perform_job(EmailWorker, %{organization_id: organization_id, emails: ["assistant"]})

    assert [email] = sent()
    assert recipients([email]) == [to_string(admin.email)]
    assert email.text_body =~ "Przez pierwsze 60 dni"
    assert email.html_body =~ "limitem 10 pytań miesięcznie"
    assert email.html_body =~ "limitem 5 pytań miesięcznie"
    assert [%{email: :assistant, variant: :free}] = deliveries(organization_id)
  end

  test "does nothing for a deleted organization" do
    assert :ok =
             perform_job(EmailWorker, %{
               organization_id: Ash.UUID.generate(),
               emails: ["analysis"]
             })

    assert sent() == []
  end

  defp deliveries(organization_id), do: Guidance.list_deliveries!(tenant: organization_id, authorize?: false)

  defp recipients(emails), do: Enum.flat_map(emails, &Enum.map(&1.to, fn {_name, address} -> address end))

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
