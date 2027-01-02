defmodule Firmowid.Guidance.NewsTest do
  @moduledoc false
  # The issues and the policy's version are set for the whole application.
  use FirmowidWeb.ConnCase, async: false
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Guidance
  alias Firmowid.Guidance.News
  alias Firmowid.Guidance.Workers.NewsWorker
  alias Firmowid.NewsFixtures.Issue
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Test.Support.AuthEmailHelpers

  # A Monday: the issue's own day, before the policy is in effect for those who have not accepted it.
  @issue_day ~D[2027-01-18]
  @reader %Scope{actor: %SystemActor{org_id: nil, role: :cross_tenant_reader}, tenant: nil}

  setup do
    for {key, value} <- [news_issues: [Issue], news_policy_version: Terms.version()] do
      Application.put_env(:firmowid, key, value)
      on_exit(fn -> Application.delete_env(:firmowid, key) end)
    end

    pin_terms_today(Date.add(Terms.effective_on(), -1))

    owner = settled_owner()
    approve()
    AuthEmailHelpers.drain_sent_emails()

    %{owner: owner}
  end

  describe "who gets the issue" do
    test "everyone in a company the policy applies to, once per person", %{owner: owner} do
      employee = user_in_org_fixture(owner.member.organization_id)
      other_company = settled_owner()
      Core.join_organization!(employee.id, other_company.member.organization_id, :employee, nil)

      assert Enum.sort(queued()) == Enum.sort([owner.id, employee.id, other_company.id])
    end

    test "nobody in a company whose owner has not accepted the policy, until it is in effect" do
      waiting = settled_owner()
      AuthEmailHelpers.drain_sent_emails()
      without_terms_acceptance(waiting)

      refute waiting.id in audience(Date.add(Terms.effective_on(), -1))
      assert :cancelled = send_to(waiting)
      assert sent() == []

      pin_terms_today(Terms.effective_on())
      assert waiting.id in audience(Terms.effective_on())
      assert :ok = send_to(waiting)
      assert recipients() == [to_string(waiting.email)]
    end

    test "nobody while the policy's version is not among the legal texts" do
      Application.put_env(:firmowid, :news_policy_version, "2999-01-01")

      assert queued() == []
    end

    test "nobody in a company that refused the policy, also once later legal texts are in effect",
         %{owner: owner} do
      # Both versions `Terms` knows came after the refused one.
      Application.put_env(:firmowid, :news_policy_version, "2026-12-01")
      without_terms_acceptance(owner, nil)
      assert owner.id in audience(Terms.effective_on())

      decision = %{
        organization_id: owner.member.organization_id,
        user_id: owner.id,
        version: "2026-12-01",
        decision: :rejected,
        ip_address: "203.0.113.7"
      }

      Ash.Seed.seed!(Core.TermsDecision, decision)
      refute owner.id in audience(Terms.effective_on())

      Ash.Seed.seed!(Core.TermsDecision, %{
        decision
        | version: Terms.version(),
          decision: :accepted
      })

      assert owner.id in audience(Terms.effective_on())
    end

    test "a company founded just before the issue, once its first days are over", %{owner: owner} do
      organization = Core.get_organization!(owner.member.organization_id, authorize?: false)
      Ash.Seed.update!(organization, %{inserted_at: ~U[2027-01-17 09:00:00Z]})

      assert queued(@issue_day) == []
      assert queued(~D[2027-01-20]) == [owner.id]
    end

    test "nobody who turned the news off, also after it was queued", %{owner: owner} do
      owner =
        Core.set_user_news_emails!(owner, false, scope: Scope.new!(owner, owner.member.organization_id))

      assert queued() == []
      assert :cancelled = send_to(owner)
      assert sent() == []
    end

    test "nobody before a superuser approves the issue as it is now", %{owner: owner} do
      [approval] = Guidance.list_news_approvals!(authorize?: false)
      Ash.Seed.update!(approval, %{fingerprint: "an earlier text"})

      assert queued() == []
      assert :cancelled = send_to(owner)

      assert_raise Ash.Error.Forbidden, fn ->
        Guidance.approve_news!(%{issue: Issue.key(), fingerprint: News.fingerprint(Issue)},
          actor: owner
        )
      end
    end
  end

  describe "sending once" do
    test "a repeated job sends nothing, and the person is not picked again", %{owner: owner} do
      assert :ok = send_to(owner)
      assert recipients() == [to_string(owner.email)]

      assert :ok = send_to(owner)
      assert sent() == []
      assert queued() == []
    end

    test "an attempt after a lost answer repeats the key, and a late one is not made", %{
      owner: owner
    } do
      assert :ok = send_to(owner)
      [%{provider_options: %{idempotency_key: key}}] = sent()

      # The answer was lost: the email went out, but nothing recorded it.
      forget_sending()
      assert queued() == []

      assert :ok = send_to(owner)
      assert [%{provider_options: %{idempotency_key: ^key}}] = sent()

      # Resend remembers the key for 24 hours.
      forget_sending(%{inserted_at: DateTime.shift(DateTime.utc_now(), day: -1)})
      assert :cancelled = send_to(owner)
      assert sent() == []
    end
  end

  test "the news and the guidance emails keep the days of rest between them", %{owner: owner} do
    organization_id = owner.member.organization_id
    assert :ok = send_to(owner)

    [delivery] = Guidance.list_news_deliveries!(authorize?: false)
    # Claimed in the evening and sent only after midnight.
    Ash.Seed.update!(delivery, %{
      inserted_at: ~U[2027-01-17 22:30:00Z],
      sent_at: ~U[2027-01-18 00:30:00Z]
    })

    assert MapSet.member?(dispatch(~D[2027-01-20]), organization_id)
    refute MapSet.member?(dispatch(~D[2027-01-21]), organization_id)

    guided = settled_owner()

    Ash.Seed.seed!(Guidance.Delivery, %{
      organization_id: guided.member.organization_id,
      email: :analysis,
      variant: :example,
      outcome: :sent,
      inserted_at: DateTime.new!(~D[2027-01-17], ~T[09:00:00])
    })

    refute guided.id in queued(~D[2027-01-19])
    assert guided.id in queued(~D[2027-01-20])
    assert MapSet.member?(dispatch(~D[2027-01-20]), guided.member.organization_id)
  end

  describe "turning the news off from the email" do
    test "the link turns it off without signing in, and the page turns it back on", %{
      conn: conn,
      owner: owner
    } do
      path = opt_out_path(owner)

      # A program that only checks the link does not open a connected page.
      get(conn, path)
      assert enabled?(owner)

      {:ok, view, _html} = live(conn, path)
      refute enabled?(owner)

      view |> element("#turn-news-on") |> render_click()
      assert enabled?(owner)

      # Losing the connection or reloading keeps the choice.
      {:ok, _view, _html} = live(conn, assert_patch(view))
      assert enabled?(owner)
    end

    test "the unsubscribe button of a mail program turns it off for that person alone", %{
      conn: conn,
      owner: owner
    } do
      colleague = user_in_org_fixture(owner.member.organization_id)
      AuthEmailHelpers.drain_sent_emails()
      assert :ok = send_to(owner)
      [%{headers: headers}] = sent()
      assert headers["List-Unsubscribe-Post"] == "List-Unsubscribe=One-Click"
      assert headers["List-Unsubscribe"] == "<#{News.opt_out_url(owner.id)}>"

      assert conn
             |> post(opt_out_path(owner), %{"List-Unsubscribe" => "One-Click"})
             |> response(200)

      refute enabled?(owner)
      assert enabled?(colleague)

      assert conn |> post("/rezygnacja-z-nowosci/wrong", %{}) |> response(404)
    end
  end

  test "the unsubscribe headers reach Resend as the object its API takes", %{owner: owner} do
    assert :ok = send_to(owner)
    [email] = sent()
    test = self()

    answer = fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:request, Jason.decode!(body)})
      Req.Test.json(conn, %{id: "sent"})
    end

    original = Application.get_env(:swoosh, :api_client)
    Application.put_env(:swoosh, :api_client, Firmowid.Mailer.ResendClient)
    on_exit(fn -> Application.put_env(:swoosh, :api_client, original) end)

    assert {:ok, %{id: "sent"}} =
             email
             |> Swoosh.Email.put_private(:client_options, plug: answer)
             |> Swoosh.Adapters.Resend.deliver(api_key: "test")

    assert_received {:request, %{"headers" => headers, "subject" => "What is new in January"}}
    assert headers == email.headers
  end

  # An owner who accepted the current legal texts, of a company old enough to get the news.
  defp settled_owner do
    owner = admin_fixture()
    organization = Core.get_organization!(owner.member.organization_id, authorize?: false)
    Ash.Seed.update!(organization, %{inserted_at: ~U[2026-11-02 10:00:00Z]})
    Ash.Seed.update!(owner, %{terms_accepted_version: Terms.version()})
  end

  defp approve do
    superuser = Ash.Seed.update!(admin_fixture(), %{system_role: :superuser})

    Guidance.approve_news!(%{issue: Issue.key(), fingerprint: News.fingerprint(Issue)},
      actor: superuser
    )

    Core.set_user_news_emails!(superuser, false, scope: Scope.new!(superuser, superuser.member.organization_id))
  end

  defp dispatch(day) do
    organizations = Core.list_organizations!(scope: @reader, load: News.policy_load())
    News.dispatch(organizations, Guidance.list_deliveries!(scope: @reader), day, @reader)
  end

  # The people the issue would go to on the day, without the days of rest between emails.
  defp audience(day) do
    organizations = Core.list_organizations!(scope: @reader, load: News.policy_load())

    members =
      Core.list_active_members_in_organizations!(Enum.map(organizations, & &1.id), scope: @reader)

    for member <- News.audience(Issue, organizations, members, [], day), do: member.user_id
  end

  # The people the issue is queued for on the day.
  defp queued(day \\ @issue_day) do
    Firmowid.Repo.delete_all(Oban.Job, prefix: "oban")
    Oban.Testing.with_testing_mode(:manual, fn -> dispatch(day) end)
    for job <- all_enqueued(worker: NewsWorker), do: job.args["user_id"]
  end

  defp send_to(user) do
    args = %{issue: Issue.key(), user_id: user.id, organization_id: user.member.organization_id}

    case perform_job(NewsWorker, args) do
      {:cancel, _reason} -> :cancelled
      result -> result
    end
  end

  defp forget_sending(changes \\ %{}) do
    [delivery] = Guidance.list_news_deliveries!(authorize?: false)
    Ash.Seed.update!(delivery, Map.put(changes, :sent_at, nil))
  end

  defp opt_out_path(user), do: user.id |> News.opt_out_url() |> URI.parse() |> Map.fetch!(:path)

  defp enabled?(user), do: Core.get_user!(user.id, authorize?: false).news_emails_enabled

  defp recipients, do: for(%{to: [{_name, address}]} <- sent(), do: address)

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
