defmodule FirmowidWeb.Assistant.Views.FloatingTest do
  @moduledoc false
  use FirmowidWeb.ConnCase
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]
  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers
  import Phoenix.LiveViewTest

  alias Firmowid.Analysis.CounterpartyCategory
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Assistant
  alias Firmowid.Assistant.Chart
  alias Firmowid.Assistant.Conversation
  alias Firmowid.Assistant.Conversation.Worker.Respond
  alias Firmowid.Assistant.InvoiceCard
  alias Firmowid.Assistant.Message
  alias Firmowid.Assistant.Note
  alias Firmowid.Assistant.Prompt
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Assistant.Transcript
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Blobs
  alias Firmowid.Core
  alias Firmowid.Core.UserRole
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceEmailRequest
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.Services.SalesInvoiceSharing
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.LocalDate
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope
  alias Firmowid.Taxes
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.LeaveRequest
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session
  alias FirmowidWeb.Assistant.Utilities.Presentation
  alias FirmowidWeb.Invoicing.Utilities.ThirdPartyRoles
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  @moduletag capture_log: true

  test "a company on the Free plan asks the assistant up to the plan's monthly questions, more in the welcome period",
       %{conn: conn} do
    Oban.Testing.with_testing_mode(:manual, fn ->
      owner = admin_fixture()
      scope = Scope.new!(owner, owner.member.organization_id)
      rules = PlanCatalog.plan!(:free)
      start_welcome_period!(scope.tenant, DateTime.shift(DateTime.utc_now(), day: -61))

      seed_conversation(
        scope,
        owner,
        :idle,
        for(
          n <- 2..rules.monthly_assistant_questions,
          do: {:user, [%{"type" => "text", "text" => "Pytanie #{n}"}]}
        )
      )

      assert {:ok, _conversation} =
               Assistant.start_conversation(%{text: "Ostatnie pytanie"}, scope: scope)

      assert [_answer] = all_enqueued(worker: Respond)

      {:ok, invoices, _html} = conn |> log_in_user(owner) |> live(~p"/fakturowanie?filtr=faktury")
      assistant = find_live_child(invoices, "floating-assistant-#{scope.tenant}")
      render_click(assistant, "new_conversation", %{"path" => "/fakturowanie"})

      render_submit(assistant, "send", %{"message" => "Jedno za dużo", "conversation_id" => "new"})

      assert has_element?(
               assistant,
               "#assistant-form [role='alert']",
               Gettext.gettext(Firmowid.Gettext, Assistant.question_limit_message())
             )

      assert [_answer] = all_enqueued(worker: Respond)

      # In the welcome period the plan allows more questions.
      assert rules.welcome_monthly_assistant_questions > rules.monthly_assistant_questions
      start_welcome_period!(scope.tenant, DateTime.utc_now())

      assert {:ok, _conversation} =
               Assistant.start_conversation(%{text: "Pytanie w okresie powitalnym"}, scope: scope)

      assert [_first, _second] = all_enqueued(worker: Respond)
    end)
  end

  defp start_welcome_period!(organization_id, started_at) do
    organization_id
    |> Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{welcome_period_started_at: started_at})
  end

  test "a question from a page over the monthly limit starts no conversation and returns to the field",
       %{conn: conn} do
    owner = admin_fixture()
    scope = Scope.new!(owner, owner.member.organization_id)
    limit = PlanCatalog.plan!(:free).monthly_assistant_questions
    start_welcome_period!(scope.tenant, DateTime.shift(DateTime.utc_now(), day: -61))

    earlier =
      seed_conversation(
        scope,
        owner,
        :idle,
        for(n <- 1..limit, do: {:user, [%{"type" => "text", "text" => "Pytanie #{n}"}]})
      )

    invoice = seed_document_invoice(scope)
    {:ok, page, _html} = conn |> log_in_user(owner) |> live(~p"/kosztowe/#{invoice.id}")
    assistant = find_live_child(page, "floating-assistant-#{scope.tenant}")
    question = "Znajdź przelew za tę fakturę."

    Oban.Testing.with_testing_mode(:manual, fn ->
      queue_answers_manually(assistant)

      render_click(assistant, "ask", %{
        "subject_type" => "cost_invoice",
        "subject_id" => invoice.id,
        "question" => " #{question} "
      })

      assert [] == all_enqueued(worker: Respond)
    end)

    assert has_element?(
             assistant,
             "#assistant-panel:not([hidden]) #assistant-form [role='alert']",
             Gettext.gettext(Firmowid.Gettext, Assistant.question_limit_message())
           )

    assert has_element?(assistant, "#firmowid-assistant[data-conversation-id=new]")
    assert_push_event(assistant, "assistant-draft", %{text: ^question})

    assert [%{id: id}] = Assistant.list_conversations!(scope: scope, page: false)
    assert id == earlier.id
    assert Assistant.count_questions_this_month(actor: owner, tenant: scope.tenant) == limit
  end

  # The view queues the answer in its own process.
  defp queue_answers_manually(assistant) do
    :sys.replace_state(assistant.pid, fn state ->
      Process.put(:oban_testing, :manual)
      state
    end)
  end

  test "the start screen suggests payment and cost questions only to roles that may see them", %{
    conn: conn
  } do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = admin.member.organization_id
    issuer = user_in_org_fixture(organization_id, %{role: :sales_invoicing})
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})

    {:ok, view, _html} = conn |> log_in_user(accountant) |> live(~p"/asystent")
    assert has_element?(view, "button[phx-value-key=overdue]")

    {:ok, view, _html} = conn |> log_in_user(issuer) |> live(~p"/asystent")
    assert has_element?(view, "#firmowid-assistant")
    refute has_element?(view, "button[phx-value-key=overdue]")
    refute has_element?(view, "button[phx-value-key=accountant]")

    assert Prompt.system(issuer) =~ "poza uprawnienia"
    refute Prompt.system(accountant) =~ "poza uprawnienia"
  end

  test "a queued confirmation of the rendered old plan cannot approve a newer plan or unlink its payment",
       %{
         conn: conn
       } do
    Oban.Testing.with_testing_mode(:manual, fn ->
      owner = admin_fixture(%{plan: :przedsiebiorca})
      scope = Scope.new!(owner, owner.member.organization_id)
      account = bank_account_fixture!(owner)

      transaction =
        Ash.Seed.seed!(Transaction, %{
          organization_id: scope.tenant,
          bank_account_id: account.id,
          amount: Money.new!(:PLN, -100),
          booking_date: ~D[2026-01-10],
          value_date: ~D[2026-01-10],
          creditor_name: "Plan Vendor",
          remittance_information_unstructured: "PLAN-INVOICE"
        })

      invoice =
        Ash.Seed.seed!(CostInvoice, %{
          organization_id: scope.tenant,
          seller: "Plan Vendor",
          seller_display_name: "Plan Vendor",
          invoice_identifier: "PLAN-INVOICE",
          amount: Money.new!(:PLN, -100),
          issue_date: ~D[2026-01-01],
          sale_date: ~D[2026-01-01],
          due_date: ~D[2026-01-20]
        })

      Invoicing.connect_cost_invoice_transactions!(invoice, [transaction.id], scope: scope)

      arguments = Jason.encode!(%{id: invoice.id, input: %{transaction_ids: [transaction.id]}})

      original_call = %{
        "type" => "tool_call",
        "id" => "old-connect",
        "name" => "connect_cost_invoice_transactions",
        "arguments" => arguments
      }

      conversation =
        seed_conversation(scope, owner, :awaiting_approval, [
          {:user, [%{"type" => "text", "text" => "Sprawdź dopasowanie płatności."}]},
          {:assistant, [%{"type" => "step"}, original_call]}
        ])

      {:ok, invoices, _html} =
        conn |> log_in_user(owner) |> live(~p"/fakturowanie?filtr=faktury")

      assistant = find_live_child(invoices, "floating-assistant-#{scope.tenant}")
      assistant |> element("#assistant-launcher") |> render_click()

      button =
        "#assistant-plan-#{conversation.version} button[phx-click='approve']:not([disabled])"

      assert has_element?(assistant, button)

      assert has_element?(
               assistant,
               "#assistant-plan-#{conversation.version} a[href='/kosztowe/#{invoice.id}']",
               "PLAN-INVOICE"
             )

      refute has_element?(assistant, "#assistant-form [role='alert']")

      [rendered_version] =
        assistant
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(button)
        |> LazyHTML.attribute("phx-value-version")

      replacement_call = %{
        original_call
        | "id" => "new-disconnect",
          "name" => "disconnect_cost_invoice_transactions"
      }

      running = Ash.Seed.update!(conversation, %{status: :running})

      current =
        running
        |> Conversation.append_response!(
          %{role: :assistant, parts: [%{"type" => "step"}, replacement_call]},
          worker_opts(scope)
        )
        |> Conversation.await_approval!(%{}, worker_opts(scope))

      assert has_element?(
               assistant,
               "#assistant-plan-#{current.version} button[phx-click='approve']:not([disabled])"
             )

      refute has_element?(assistant, "#assistant-plan-#{rendered_version}")

      # Reproduce an already queued browser click: keep the version actually
      # rendered earlier, even though the real resource notifier delivered the new plan.
      render_click(assistant, "approve", %{
        "version" => rendered_version,
        "conversation-id" => conversation.id
      })

      assert has_element?(assistant, "#assistant-form [role='alert']")
      assert has_element?(assistant, "#assistant-plan-#{current.version}")
      refute has_element?(assistant, "#assistant-working")
      assert [] == all_enqueued(worker: Respond)

      persisted = Assistant.get_conversation!(conversation.id, scope: scope)
      assert persisted.status == :awaiting_approval
      assert persisted.version == current.version
      assert persisted.approvals == %{}

      other =
        seed_conversation(
          scope,
          owner,
          :awaiting_approval,
          [
            {:user, [%{"type" => "text", "text" => "Osobna rozmowa o płatności."}]},
            {:assistant, [%{"type" => "step"}, replacement_call]}
          ],
          current.version
        )

      assistant |> element("#assistant-history-toggle") |> render_click()

      assert has_element?(
               assistant,
               "#assistant-history-#{current.id}",
               "Sprawdź dopasowanie płatności."
             )

      assistant |> element("#assistant-history-#{other.id}") |> render_click()
      assert has_element?(assistant, "#firmowid-assistant[data-conversation-id='#{other.id}']")

      # Equal revisions in different conversations do not make consent transferable.
      for decision <- ["approve", "deny"] do
        render_click(assistant, decision, %{
          "version" => to_string(current.version),
          "conversation-id" => current.id
        })
      end

      assert [] == all_enqueued(worker: Respond)
      assert Assistant.get_conversation!(other.id, scope: scope).status == :awaiting_approval
      assert Assistant.get_conversation!(other.id, scope: scope).approvals == %{}

      # The browser hook supplies the current page even after sticky LiveView navigation.
      render_click(assistant, "new_conversation", %{"path" => "/fakturowanie"})
      assert has_element?(assistant, "#firmowid-assistant[data-conversation-id='new']")
      refute has_element?(assistant, "#assistant-plan-#{current.version}")

      render_submit(assistant, "send", %{
        "message" => "Queued message",
        "conversation_id" => other.id
      })

      assert [] == all_enqueued(worker: Respond)
      assert has_element?(assistant, "#assistant-form [role='alert']")

      render_click(assistant, "new_conversation", %{"path" => "/kosztowe/#{invoice.id}"})

      assert has_element?(
               assistant,
               "#assistant-panel a[href='/kosztowe/#{invoice.id}']",
               "PLAN-INVOICE"
             )

      refute has_element?(assistant, "#firmowid-assistant[data-conversation-id='new']")
      refute has_element?(assistant, "#assistant-working")
      assert [] == all_enqueued(worker: Respond)

      assistant |> element("#assistant-history-toggle") |> render_click()
      assistant |> element("#assistant-history-#{current.id}") |> render_click()
      assert has_element?(assistant, "#assistant-plan-#{current.version}")
      assert Assistant.get_conversation!(current.id, scope: scope).status == :awaiting_approval

      assert [%{id: invoice_id}] =
               Finances.get_transaction!(transaction.id, scope: scope, load: [:cost_invoices]).cost_invoices

      assert invoice_id == invoice.id
    end)
  end

  describe "asking from a page starts a conversation about its record with the question sent" do
    setup %{conn: conn} do
      owner = admin_fixture(%{plan: :przedsiebiorca})
      # Without a connected bank an invoice's page has no transfers to search and no button.
      account = bank_account_fixture!(owner, %{gocardless_id: "connected"})

      %{
        conn: log_in_user(conn, owner),
        scope: Scope.new!(owner, owner.member.organization_id),
        account: account
      }
    end

    test "on a cost invoice", %{conn: conn, scope: scope} do
      invoice = seed_document_invoice(scope)

      assert_asked(
        conn,
        scope,
        {~p"/kosztowe/#{invoice.id}", "#invoice-assistant"},
        {"cost_invoice", invoice.id},
        "Find the transfer that paid this invoice, also among transactions the proposals do not show."
      )
    end

    test "on a sales invoice", %{conn: conn, scope: scope} do
      invoice = seed_draft(scope, %{invoice_number: "FV/9/2026", ksef_number: "KSEF-9"})

      assert_asked(
        conn,
        scope,
        {~p"/sprzedazowe/#{invoice.id}", "#invoice-assistant"},
        {"sales_invoice", invoice.id},
        "Find the payment for this invoice, also among transactions the proposals do not show."
      )
    end

    test "on a transaction", %{conn: conn, scope: scope, account: account} do
      transaction =
        Ash.Seed.seed!(Transaction, %{
          organization_id: scope.tenant,
          bank_account_id: account.id,
          amount: Money.new!(:PLN, -100),
          booking_date: ~D[2026-01-10],
          value_date: ~D[2026-01-10],
          creditor_name: "Acme Sp. z o.o."
        })

      assert_asked(
        conn,
        scope,
        {~p"/transakcje/#{transaction.id}", "#transaction-assistant"},
        {"transaction", transaction.id},
        "Find the invoices this transaction pays, also among those the proposals do not show."
      )
    end
  end

  defp assert_asked(conn, scope, {path, button}, {type, id}, question) do
    question = Gettext.gettext(Firmowid.Gettext, question)
    {:ok, page, _html} = live(conn, path)
    assistant = find_live_child(page, "floating-assistant-#{scope.tenant}")

    # The button pushes to the assistant, another LiveView, which LiveViewTest does not follow.
    [push] =
      page
      |> element(button)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("phx-click")

    assert [["push", %{"event" => event, "target" => "#firmowid-assistant", "value" => value}]] =
             Jason.decode!(push)

    Oban.Testing.with_testing_mode(:manual, fn ->
      queue_answers_manually(assistant)
      render_click(assistant, event, value)

      assert has_element?(assistant, "#assistant-panel:not([hidden])", question)
      assert has_element?(assistant, "#assistant-working")
      assert [_answer] = all_enqueued(worker: Respond)
    end)

    assert [conversation] = Assistant.list_conversations!(scope: scope, page: false)
    assert %{"type" => ^type, "id" => ^id} = conversation.subject

    assert [%{role: :user, parts: [%{"type" => "text", "text" => ^question}]}] =
             Assistant.list_messages!(%{conversation_id: conversation.id},
               scope: scope,
               page: false
             )
  end

  test "an invoice the assistant shows gets a card with its document only if the user may see it",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    issuer = user_fixture(%{role: :sales_invoicing, organization_id: scope.tenant})
    stranger = admin_fixture()

    sales = seed_draft(scope)
    cost = seed_document_invoice(scope)
    foreign = seed_draft(Scope.new!(stranger, stranger.member.organization_id))

    shown = [{"sales", sales.id}, {"cost", cost.id}, {"foreign", foreign.id}]

    for {user, visible} <- [{owner, ["sales", "cost"]}, {issuer, ["sales"]}] do
      user_scope = Scope.new!(user, scope.tenant)
      {_tool, show} = InvoiceCard.tool(user_scope)

      results =
        for {name, id} <- shown, into: %{} do
          kind = if name == "cost", do: "cost", else: "sales"
          {:ok, content} = show.(%{"kind" => kind, "id" => id}, %{})
          {name, content}
        end

      for {name, content} <- results, do: assert(content =~ ~s("shown":true) == name in visible)

      # As if every call had succeeded: the card depends on the user's access now, not back then.
      seed_conversation(user_scope, user, :idle, [
        {:user, [%{"type" => "text", "text" => "Pokaż mi ostatnią fakturę."}]},
        {:assistant,
         for {name, id} <- shown do
           arguments =
             Jason.encode!(%{kind: if(name == "cost", do: "cost", else: "sales"), id: id})

           %{
             "type" => "tool_call",
             "id" => name,
             "name" => "show_invoice",
             "arguments" => arguments
           }
         end},
        {:tool,
         for {name, _id} <- shown do
           %{
             "type" => "tool_result",
             "id" => name,
             "name" => "show_invoice",
             "content" => ~s({"shown":true})
           }
         end}
      ])

      {:ok, page, _html} = conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury")
      assistant = find_live_child(page, "floating-assistant-#{scope.tenant}")

      for {name, _id} <- shown do
        assert has_element?(assistant, "#assistant-document-#{name}") == name in visible
      end

      assert has_element?(
               assistant,
               "#assistant-download-sales[data-download-url^='/sprzedazowe/#{sales.id}/pobierz']"
             )

      assistant
      |> element("#assistant-document-sales button[phx-click='invoice_open']")
      |> render_click()

      assert has_element?(
               assistant,
               "#assistant-pdf-sales[data-pdf-url^='/sprzedazowe/#{sales.id}/pdf']"
             )
    end
  end

  test "a chart shows the numbers of its call, and a call that would mislead shows none", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    {_tool, show} = Chart.tool()

    chart = fn bars ->
      %{
        "title" => "Koszty w tym roku",
        "kind" => "months",
        "measure" => "costs",
        "unit" => "PLN",
        "bars" => for({label, value} <- bars, do: %{"label" => label, "value" => value})
      }
    end

    calls = [
      {"drawn", chart.([{"2026-01", 1200.5}, {"2026-02", 800}, {"2026-03", nil}])},
      {"missing-month", chart.([{"2026-01", 1200.5}, {"2026-03", 800}])},
      {"negative-costs", chart.([{"2026-01", -1200.5}, {"2026-02", -800}])},
      {"no-value",
       update_in(
         chart.([{"2026-01", 1}, {"2026-02", 2}, {"2026-03", 3}]),
         ["bars", Access.at(2)],
         &Map.delete(&1, "value")
       )},
      {"one-number", chart.([{"2026-01", 1200.5}, {"2026-02", nil}])}
    ]

    seed_conversation(scope, owner, :idle, [
      {:user, [%{"type" => "text", "text" => "Jak zmieniały się koszty w tym roku?"}]},
      {:assistant,
       for {id, arguments} <- calls do
         %{
           "type" => "tool_call",
           "id" => id,
           "name" => "show_chart",
           "arguments" => Jason.encode!(arguments)
         }
       end},
      {:tool,
       for {id, arguments} <- calls do
         {:ok, content} = show.(arguments, %{})
         %{"type" => "tool_result", "id" => id, "name" => "show_chart", "content" => content}
       end}
    ])

    assistant = open_assistant(conn, owner)

    for {id, _arguments} <- calls do
      assert has_element?(assistant, "#assistant-chart-#{id}") == (id == "drawn")
    end

    numbers =
      assistant
      |> element("#assistant-chart-drawn-numbers")
      |> render()
      |> String.replace("\u00A0", " ")

    assert numbers =~ "1200,50 zł" or numbers =~ "1 200,50 zł"
    assert numbers =~ "800,00 zł"
    assert numbers =~ "Niedomknięty"
  end

  test "a malformed pending plan stays rejectable and cannot be approved",
       %{conn: conn} do
    Oban.Testing.with_testing_mode(:manual, fn ->
      owner = admin_fixture(%{plan: :przedsiebiorca})
      scope = Scope.new!(owner, owner.member.organization_id)

      # AshAI may ask for approval before validating tool names and arguments.
      malformed_calls = [
        %{
          "type" => "tool_call",
          "id" => "malformed-json",
          "name" => "restore_transaction_for_matching",
          "arguments" => "{"
        },
        %{
          "type" => "tool_call",
          "id" => "malformed-ids",
          "name" => "connect_sales_invoice_transactions",
          "arguments" =>
            Jason.encode!(%{
              id: Ash.UUID.generate(),
              input: %{transaction_ids: "invalid"}
            })
        },
        %{
          "type" => "tool_call",
          "id" => "malformed-name",
          "name" => "invented_operation",
          "arguments" => "{}"
        }
      ]

      conversation =
        seed_conversation(scope, owner, :awaiting_approval, [
          {:user, [%{"type" => "text", "text" => "Przygotuj zmianę."}]},
          {:assistant, [%{"type" => "step"} | malformed_calls]}
        ])

      {:ok, invoices, _html} =
        conn |> log_in_user(owner) |> live(~p"/fakturowanie?filtr=faktury")

      assistant = find_live_child(invoices, "floating-assistant-#{scope.tenant}")
      assistant |> element("#assistant-launcher") |> render_click()

      plan = "#assistant-plan-#{conversation.version}"

      assert has_element?(assistant, plan)
      assert has_element?(assistant, "#{plan} button[phx-click='deny']:not([disabled])")
      refute has_element?(assistant, "#{plan} button[phx-click='approve']")
      assert has_element?(assistant, "#{plan} p", "Odrzuć tę propozycję")
      assert has_element?(assistant, "#{plan} h4", "Nieznana operacja")

      assert {:ok, denied} =
               Assistant.respond_to_plan(
                 conversation,
                 %{decision: :deny, expected_version: conversation.version},
                 scope: scope
               )

      assert denied.approvals == %{
               "malformed-json" => "deny",
               "malformed-ids" => "deny",
               "malformed-name" => "deny"
             }

      assert denied.status == :running
      assert [%{args: args}] = all_enqueued(worker: Respond)
      assert args["metadata"] == %{"run_id" => denied.run_id, "impersonated?" => false}
    end)
  end

  test "a draft update card shows the buyer's tax ID and address it changes", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    draft = seed_draft(scope)

    arguments =
      Jason.encode!(%{
        id: draft.id,
        input: %{buyer_id: "1234563218", buyer_address: "ul. Inna 2, Kraków"}
      })

    conversation =
      seed_conversation(scope, owner, :awaiting_approval, [
        {:user, [%{"type" => "text", "text" => "Zmień nabywcę."}]},
        {:assistant,
         [
           %{
             "type" => "tool_call",
             "id" => "revise",
             "name" => "update_sales_invoice_draft",
             "arguments" => arguments
           }
         ]}
      ])

    {:ok, invoices, _html} =
      conn |> log_in_user(owner) |> live(~p"/fakturowanie?filtr=faktury")

    assistant = find_live_child(invoices, "floating-assistant-#{scope.tenant}")
    assistant |> element("#assistant-launcher") |> render_click()

    plan = "#assistant-plan-#{conversation.version}"

    assert has_element?(assistant, "#{plan} button[phx-click='approve']:not([disabled])")
    assert has_element?(assistant, "#{plan} del", "1111111111")
    assert has_element?(assistant, "#{plan} ins", "1234563218")
    assert has_element?(assistant, "#{plan} del", "ul. Przykładowa 1, Warszawa")
    assert has_element?(assistant, "#{plan} ins", "ul. Inna 2, Kraków")
  end

  test "an add sessions card shows which sessions are remote work", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    project = Ash.Seed.seed!(Project, %{organization_id: scope.tenant, name: "Projekt testowy"})

    arguments =
      Jason.encode!(%{
        input: %{
          sessions: [
            %{
              title: "Przegląd",
              project_id: project.id,
              start_datetime: "2026-11-04T08:00:00+01:00",
              end_datetime: "2026-11-04T10:00:00+01:00",
              is_remote: true
            }
          ]
        }
      })

    conversation =
      seed_conversation(scope, owner, :awaiting_approval, [
        {:user, [%{"type" => "text", "text" => "Dodaj rano."}]},
        {:assistant,
         [
           %{
             "type" => "tool_call",
             "id" => "add",
             "name" => "add_sessions",
             "arguments" => arguments
           }
         ]}
      ])

    {:ok, invoices, _html} =
      conn |> log_in_user(owner) |> live(~p"/fakturowanie?filtr=faktury")

    assistant = find_live_child(invoices, "floating-assistant-#{scope.tenant}")
    assistant |> element("#assistant-launcher") |> render_click()

    plan = "#assistant-plan-#{conversation.version}"

    assert has_element?(assistant, "#{plan} ins", "04.11.2026, 08:00–10:00 · Przegląd")
    assert has_element?(assistant, "#{plan} dt", "Praca zdalna")
  end

  test "a profile card shows a bank account number the member does not have yet", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    plan =
      open_plan(conn, owner, "update_profile", %{
        input: %{name: "Jan Kowalski", bank_account_number: "PL61109010140000071219812874"}
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} ins", "Jan Kowalski")
    assert has_element?(plan.view, "#{plan.id} dt", "Numer konta bankowego")
    assert has_element?(plan.view, "#{plan.id} ins", "PL61109010140000071219812874")
  end

  test "a bank synchronization card lists the accounts to ask and tells which are left out", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    now = DateTime.utc_now(:second)

    [due, fetched] =
      for id <- ["due", "fetched"], do: bank_account_fixture!(owner, %{gocardless_id: id})

    bank_sync_fixture!(due, DateTime.shift(now, hour: -2))
    bank_sync_fixture!(fetched, DateTime.shift(now, minute: -20))

    limited =
      bank_account_fixture!(owner, %{
        gocardless_id: "limited",
        sync_limited_until: DateTime.shift(now, hour: 2)
      })

    by_hand = bank_account_fixture!(owner)

    plan = open_plan(conn, owner, "sync_bank_accounts", %{})

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} dt", due.name)

    for account <- [fetched, limited] do
      refute has_element?(plan.view, "#{plan.id} dt", account.name)
      assert has_element?(plan.view, "#{plan.id} [data-warning]", account.name)
    end

    refute has_element?(plan.view, plan.id, by_hand.name)
  end

  test "a bank synchronization that would ask no bank says why and cannot be approved", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    account = bank_account_fixture!(owner, %{gocardless_id: "fetched"})
    bank_sync_fixture!(account, DateTime.shift(DateTime.utc_now(), minute: -20))

    plan = open_plan(conn, owner, "sync_bank_accounts", %{})

    refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} [data-refusal]", account.name)
  end

  test "an add sessions card reads remote work the way the action casts it", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    project =
      Ash.Seed.seed!(Project, %{
        organization_id: owner.member.organization_id,
        name: "Projekt testowy"
      })

    plan =
      open_plan(conn, owner, "add_sessions", %{
        input: %{
          sessions: [
            %{
              title: "Przegląd",
              project_id: project.id,
              start_datetime: "2026-11-04T08:00:00+01:00",
              end_datetime: "2026-11-04T10:00:00+01:00",
              is_remote: "true"
            }
          ]
        }
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} dt", "Praca zdalna")
  end

  test "a draft card shows the outer value an inner null leaves in place", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id))

    # The action keeps the outer true: a null on a field with a default means "left out".
    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{is_reverse_charge: true, input: %{is_reverse_charge: nil}}
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} dt", "Reverse charge")
  end

  test "a draft card ignores a null on a field with a default, as the action does", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    draft = seed_draft(scope, %{is_reverse_charge: true})

    # Strict tool schemas make the model send a null for every field it leaves out.
    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{buyer_address: "ul. Inna 2, Kraków", is_reverse_charge: nil}
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} ins", "ul. Inna 2, Kraków")
    refute has_element?(plan.view, "#{plan.id} dt", "Reverse charge")
  end

  test "a profile card shows the correspondence address the same-address flag clears", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    Ash.Seed.update!(owner.member, %{correspondence_address: "ul. Stara 1, 00-001 Warszawa"})

    plan =
      open_plan(conn, owner, "update_profile", %{
        input: %{
          is_same_correspondence_address: true,
          correspondence_address: "ul. Nowa 2, 00-002 Warszawa"
        }
      })

    assert has_element?(plan.view, "#{plan.id} dt", "Adres korespondencyjny")
    assert has_element?(plan.view, "#{plan.id} del", "ul. Stara 1, 00-001 Warszawa")
    refute has_element?(plan.view, "#{plan.id} ins", "ul. Nowa 2, 00-002 Warszawa")
  end

  test "a draft card whose inner input is not a map stays rejectable", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id))

    # The action decodes a JSON string into the map it applies; the card does not.
    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{input: Jason.encode!(%{buyer_address: "ul. Inna 2, Kraków"})}
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='deny']:not([disabled])")
    refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
  end

  test "a note card whose note is not text stays rejectable", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id))

    plan =
      open_plan(conn, owner, "update_sales_invoice_internal_note", %{
        id: draft.id,
        input: %{internal_note: %{text: "Zapłacone"}}
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='deny']:not([disabled])")
    refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
  end

  test "a draft card shows the counterparty a revision unlinks", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    counterparty =
      Ash.Seed.seed!(Counterparty, %{
        organization_id: scope.tenant,
        type: :company,
        full_name: "Acme Sp. z o.o.",
        country: "PL",
        tax_id: "1234563218",
        normalized_tax_id: "1234563218"
      })

    draft = seed_draft(scope, %{counterparty_id: counterparty.id})

    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{counterparty_id: nil}
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} dt", "Kontrahent")
    assert has_element?(plan.view, "#{plan.id} del", "Acme Sp. z o.o.")
  end

  test "a draft card shows the buyer type, PESEL, cash accounting, GTU code and mail country", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id))

    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{
          buyer_type: "individual",
          buyer_given_name: "Jan",
          buyer_surname: "Kowalski",
          buyer_pesel: "44051401359",
          buyer_is_different_mail_address: true,
          buyer_mail_address: "Musterstrasse 1, 10115 Berlin",
          buyer_mail_country: "DE",
          is_cash_account: true,
          sales_invoice_items: [
            %{
              index: 0,
              name: "Consulting",
              quantity: 1,
              unit: "szt",
              unit_price: 100,
              vat_rate: "23",
              gtu: "GTU_12",
              # A strict tool schema makes the model send every field, null when left out.
              annex_15: nil
            }
          ]
        }
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")

    for label <- ["Rodzaj nabywcy", "PESEL", "Kraj adresu korespondencyjnego", "Metoda kasowa"] do
      assert has_element?(plan.view, "#{plan.id} dt", label)
    end

    assert has_element?(plan.view, "#{plan.id} del", "Firma")
    assert has_element?(plan.view, "#{plan.id} ins", "Osoba prywatna")
    assert has_element?(plan.view, "#{plan.id} ins", "44051401359")
    assert has_element?(plan.view, "#{plan.id} ins", "DE")
    assert has_element?(plan.view, "#{plan.id} ins", "GTU_12")
  end

  test "a draft card shows only the invoice lines that change, field by field", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    draft = seed_draft(scope)

    consulting = %{name: "Consulting", quantity: 1, unit: "szt", unit_price: 100, vat_rate: "23"}
    support = %{name: "Support", quantity: 2, unit: "szt", unit_price: 50, vat_rate: "23"}

    draft.sales_invoice_items |> hd() |> Ash.Seed.update!(%{annex_15: false})

    revise = fn items ->
      plan =
        open_plan(conn, owner, "update_sales_invoice_draft", %{
          id: draft.id,
          input: %{sales_invoice_items: items}
        })

      assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
      plan
    end

    # One field of one line.
    plan = revise.([Map.put(consulting, :annex_15, true)])
    changed = "#{plan.id} li[data-item='changed']"
    assert has_element?(plan.view, changed, "Consulting")
    assert has_element?(plan.view, "#{changed} span", "Załącznik 15:")
    assert has_element?(plan.view, "#{changed} del", "Nie")
    assert has_element?(plan.view, "#{changed} ins", "Tak")
    refute has_element?(plan.view, "#{changed} span", "Ilość:")
    assert has_element?(plan.view, "#{changed} p.role-secondary", ~r/1 szt × .* netto · VAT 23%/)

    # A changed quantity leaves the unit and the price named one by one.
    plan = revise.([%{consulting | quantity: 3}])
    details = "#{plan.id} li[data-item='changed'] p.role-secondary"
    assert has_element?(plan.view, details, ~r/Jednostka: szt · Cena netto: 100,00.zł · VAT 23%/u)

    # An added line, the saved one listed as unchanged.
    plan = revise.([consulting, support])
    assert has_element?(plan.view, "#{plan.id} li[data-item='added'] ins", "Support")
    assert has_element?(plan.view, "#{plan.id} li[data-item='added'] ins", "VAT 23%")
    refute has_element?(plan.view, "#{plan.id} li[data-item='changed']")
    assert has_element?(plan.view, "#{plan.id} p", "Bez zmian")
    assert has_element?(plan.view, "#{plan.id} li[data-unchanged]", "Consulting")

    # A removed line.
    Ash.Seed.seed!(
      SalesInvoiceItem,
      Map.merge(support, %{index: 1, organization_id: scope.tenant, sales_invoice_id: draft.id})
    )

    plan = revise.([consulting])
    assert has_element?(plan.view, "#{plan.id} li[data-item='removed'] del", "Support")

    # Of many unchanged lines only the first five are listed.
    for index <- 2..6 do
      Ash.Seed.seed!(
        SalesInvoiceItem,
        Map.merge(support, %{
          name: "Support #{index}",
          index: index,
          organization_id: scope.tenant,
          sales_invoice_id: draft.id
        })
      )
    end

    kept = [consulting, support] ++ Enum.map(2..6, &%{support | name: "Support #{&1}"})
    plan = revise.(List.update_at(kept, 0, &Map.put(&1, :annex_15, true)))
    assert has_element?(plan.view, "#{plan.id} li[data-unchanged]", "Support 4")
    refute has_element?(plan.view, "#{plan.id} li[data-unchanged]", "Support 6")
    assert has_element?(plan.view, "#{plan.id} li", "i jeszcze 1")

    # Lines that cannot be told apart, or that change places, are shown whole.
    for items <- [[support, consulting], [consulting, %{support | name: "Consulting"}]] do
      plan = revise.(items)
      refute has_element?(plan.view, "#{plan.id} li[data-item]")
      assert has_element?(plan.view, "#{plan.id} del", "Support")
      assert has_element?(plan.view, "#{plan.id} ins", "Consulting")
    end
  end

  test "a draft card cannot be approved when saved line fields it shows as removed would stay", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    draft = seed_draft(scope)
    saved = draft.sales_invoice_items |> hd() |> Ash.Seed.update!(%{gtu: "GTU_12"})

    line = %{
      id: saved.id,
      name: "Consulting",
      quantity: 2,
      unit: "szt",
      unit_price: 100,
      vat_rate: "23"
    }

    approve = "button[phx-click='approve']"
    revise = &open_plan(conn, owner, "update_sales_invoice_draft", %{id: draft.id, input: &1})

    # Beside `input` the id updates the saved line, which keeps the GTU the call leaves out. Two
    # lines with one id save as one, and a line may also come as JSON text.
    said = Map.put(line, :gtu, nil)

    for lines <- [
          [line],
          [said, %{said | id: String.upcase(saved.id), name: "Support"}],
          [Jason.encode!(line)]
        ] do
      plan = revise.(%{sales_invoice_items: lines})
      refute has_element?(plan.view, "#{plan.id} #{approve}")

      assert has_element?(
               plan.view,
               "#{plan.id} button[phx-click='deny'][data-variant='tertiary']"
             )

      assert has_element?(plan.view, "#assistant-form p", "Odrzuć tę zmianę, zanim")

      assert has_element?(
               plan.view,
               "#{plan.id} [data-refusal] span",
               "Nie możesz zatwierdzić tej zmiany"
             )

      assert has_element?(
               plan.view,
               "#{plan.id} [data-refusal]",
               "Kliknij „Odrzuć” i napisz asystentowi"
             )

      refute has_element?(plan.view, "#{plan.id} p", "Zapiszemy tylko zmiany")
    end

    # Rejecting the card tells the assistant why.
    plan = revise.(%{sales_invoice_items: [line]})

    # Left in the queue, the assistant's turn does not run; the view queues it in its own process.
    Oban.Testing.with_testing_mode(:manual, fn ->
      :sys.replace_state(plan.view.pid, fn state ->
        Process.put(:oban_testing, :manual)
        state
      end)

      plan.view |> element("#{plan.id} button[phx-click='deny']") |> render_click()
    end)

    assert %{"call-1" => %{"refusal" => "Nie mamy pewności" <> _}} =
             Assistant.get_conversation!(plan.conversation_id, scope: scope).approvals

    # Said outright, or with the lines replaced, the card is right.
    for input <- [
          %{sales_invoice_items: [Map.put(line, :gtu, nil)]},
          %{input: %{sales_invoice_items: [line]}}
        ] do
      plan = revise.(input)
      assert has_element?(plan.view, "#{plan.id} #{approve}:not([disabled])")
      assert has_element?(plan.view, "#{plan.id} button[phx-click='deny'][data-variant='ghost']")
      assert has_element?(plan.view, "#assistant-form p", "Potwierdź lub odrzuć,")
      assert has_element?(plan.view, "#{plan.id} del", "GTU_12")
      assert has_element?(plan.view, "#{plan.id} p", "Zapiszemy tylko zmiany")
    end
  end

  test "a draft card shows a price in a currency without minor units as it is saved", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id), %{currency: "JPY"})
    draft.sales_invoice_items |> hd() |> Ash.Seed.update!(%{unit_price: Decimal.new("1.4")})

    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{
          sales_invoice_items: [
            %{name: "Consulting", quantity: 1, unit: "szt", unit_price: 1.5, vat_rate: "23"}
          ]
        }
      })

    assert has_element?(plan.view, "#{plan.id} del", ~r/1,4.JPY/u)
    assert has_element?(plan.view, "#{plan.id} ins", ~r/1,5.JPY/u)
  end

  test "the card of a new advance invoice draft can be approved", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Sprzedawcy 3, Gdańsk"})

    payment_date = Date.utc_today() |> Date.add(-1) |> Date.to_iso8601()

    plan =
      open_plan(conn, owner, "create_sales_invoice_draft", %{
        input: %{
          ksef_invoice_kind: "advance",
          buyer_type: "company",
          buyer_full_name: "Acme Sp. z o.o.",
          buyer_id: "1234567819",
          buyer_address: "ul. Przykładowa 1, 00-001 Warszawa",
          sale_date: payment_date,
          due_date: payment_date,
          payment_method: "card",
          sales_invoice_items: [
            %{name: "Abonament", quantity: 1, unit: "szt", unit_price: 99, vat_rate: "23"}
          ]
        }
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} ins", "Acme Sp. z o.o.")

    # The sale date of an advance invoice is the day the payment was received; nothing is due.
    payment_date_label =
      Gettext.with_locale(Firmowid.Gettext, "pl", fn ->
        Gettext.gettext(Firmowid.Gettext, "Payment date")
      end)

    assert has_element?(plan.view, "#{plan.id} dt", payment_date_label)
    refute has_element?(plan.view, "#{plan.id} dt", "Data sprzedaży")
    refute has_element?(plan.view, "#{plan.id} dt", "Termin płatności")
  end

  test "the card of a copied draft names the invoice and shows what the draft will hold", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    invoice =
      owner
      |> Scope.new!(owner.member.organization_id)
      |> seed_draft(%{invoice_number: "FV/8/2026"})

    plan =
      open_plan(conn, owner, "copy_sales_invoice_to_draft", %{
        input: %{invoice_id: invoice.id, sale_date: "2026-02-01", due_date: "2026-02-15"}
      })

    assert has_element?(plan.view, plan.id, "FV/8/2026")
    assert has_element?(plan.view, "#{plan.id} ins", "Acme Sp. z o.o.")
    assert has_element?(plan.view, "#{plan.id} ins", "Consulting")
    assert has_element?(plan.view, "#{plan.id} dt", "Termin płatności")
    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
  end

  test "a draft card shows the invoice type it changes", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id))

    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{
          invoice_type: "foreign",
          currency: "EUR",
          buyer_id: "123456789",
          buyer_country: "DE",
          buyer_address: "Teststrasse 1, 10115 Berlin"
        }
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    assert has_element?(plan.view, "#{plan.id} dt", "Rodzaj faktury")
    assert has_element?(plan.view, "#{plan.id} del", "Faktura krajowa")
    assert has_element?(plan.view, "#{plan.id} ins", "Faktura zagraniczna")
  end

  test "a draft card that changes only a field it has no row for cannot be approved", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    # The revision refreshes the seller's address from the organization; the card has no row for it.
    # The draft is paid in cash, which the invoice actions store as cash accounting too.
    draft = seed_draft(scope, %{seller_address: "ul. Dawna 9, Gdańsk", is_cash_account: true})

    plan = open_plan(conn, owner, "update_sales_invoice_draft", %{id: draft.id, input: %{}})

    assert has_element?(plan.view, "#{plan.id} button[phx-click='deny']:not([disabled])")
    refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    refute has_element?(plan.view, plan.id, "To niczego nie zmienia")
  end

  test "a draft card linking a counterparty of another organization cannot be approved", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id))
    stranger = admin_fixture(%{plan: :przedsiebiorca})

    counterparty =
      Ash.Seed.seed!(Counterparty, %{
        organization_id: stranger.member.organization_id,
        type: :company,
        full_name: "Acme Sp. z o.o.",
        country: "PL",
        tax_id: "1234563218",
        normalized_tax_id: "1234563218"
      })

    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{buyer_address: "ul. Inna 2, Kraków", counterparty_id: counterparty.id}
      })

    assert has_element?(plan.view, "#{plan.id} button[phx-click='deny']:not([disabled])")
    refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    refute has_element?(plan.view, plan.id, "Acme Sp. z o.o.")
  end

  test "an expected transaction card shows what it saves, and a delete card that it is final", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    expected =
      Finances.create_manual_expected_transaction!(
        %{date: ~D[2026-11-20], amount: Money.new!(:PLN, -100), description: "Czynsz"},
        scope: scope
      )

    changed =
      open_plan(conn, owner, "update_expected_transaction", %{
        id: expected.id,
        input: %{date: "2026-11-25", amount: nil, description: nil, counterparty_name: nil}
      })

    assert has_element?(changed.view, "#{changed.id} del", "20.11.2026")
    assert has_element?(changed.view, "#{changed.id} ins", "25.11.2026")
    assert has_element?(changed.view, "#{changed.id} button[phx-click='approve']:not([disabled])")

    same =
      open_plan(conn, owner, "update_expected_transaction", %{
        id: expected.id,
        input: %{date: "2026-11-20"}
      })

    assert has_element?(same.view, same.id, "Czynsz")
    assert has_element?(same.view, "#{same.id} [data-refusal]", "To niczego nie zmienia")

    for input <- [
          %{date: "2026-11-20"},
          %{date: "jutro", amount: %{amount: "-1", currency: "PLN"}, description: "Czynsz"}
        ] do
      malformed = open_plan(conn, owner, "create_expected_transaction", %{input: input})
      refute has_element?(malformed.view, "#{malformed.id} [data-refusal]")

      refute has_element?(
               malformed.view,
               "#{malformed.id} button[phx-click='approve']:not([disabled])"
             )
    end

    deleted = open_plan(conn, owner, "delete_expected_transaction", %{id: expected.id})
    assert has_element?(deleted.view, deleted.id, "Czynsz")
    assert has_element?(deleted.view, "#{deleted.id} [data-warning]")
    assert has_element?(deleted.view, "#{deleted.id} button[phx-click='approve']:not([disabled])")

    assert has_element?(
             deleted.view,
             "#{deleted.id} [data-plan-approve][data-variant='destructive']"
           )

    assert has_element?(deleted.view, "#{deleted.id} [data-plan-approve]", "Usuń")
    assert has_element?(deleted.view, "#assistant-form p", "Potwierdź lub odrzuć,")
    refute has_element?(deleted.view, "#{deleted.id} p", "Zapiszemy tylko zmiany")

    Ash.Seed.update!(expected, %{forecast_key: "vat:2026-11"})
    forecast = open_plan(conn, owner, "delete_expected_transaction", %{id: expected.id})
    assert has_element?(forecast.view, forecast.id, "Czynsz")
    assert has_element?(forecast.view, "#{forecast.id} [data-refusal]")
    refute has_element?(forecast.view, "#{forecast.id} [data-warning]")

    refute has_element?(
             forecast.view,
             "#{forecast.id} button[phx-click='approve']:not([disabled])"
           )
  end

  test "a business trip card names the trip, the person, the dates and the part the transfer pays",
       %{conn: conn} do
    owner = trip_owner()
    transfer = seed_transfer(owner, -500)
    trip = seed_trip(owner)
    # Another trip of the same person with the same title.
    second = seed_trip(owner, %{start_date: ~D[2026-01-19], end_date: ~D[2026-01-20]})

    for {trip, dates} <- [{trip, "12-13.01.2026"}, {second, "19-20.01.2026"}] do
      card = open_trip_plan(conn, owner, transfer, trip.id)
      assert has_element?(card.view, card.id, "Jan Kowalski")

      for {value, row} <-
            Enum.with_index(["Wyjazd do klienta", "Anna Nowak", dates, "Zaliczka"], 1),
          do: assert(has_element?(card.view, "#{card.id} dl > div:nth-of-type(#{row}) ins", value))

      # The dates never break at their hyphen, and the reference says nothing to a reader.
      assert has_element?(card.view, "#{card.id} ins.text-nowrap", dates)
      refute has_element?(card.view, card.id, trip.reference)
      assert has_element?(card.view, "#{card.id} button[phx-click='approve']:not([disabled])")
    end

    # A trip that is not there has no data to show, only the reason.
    unknown = open_trip_plan(conn, owner, transfer, Ash.UUIDv7.generate())

    assert has_element?(
             unknown.view,
             "#{unknown.id} [data-refusal]",
             translated("The business trip was not found in the organization.")
           )

    refute has_element?(unknown.view, "#{unknown.id} dd")
    refute has_element?(unknown.view, "#{unknown.id} button[phx-click='approve']")
    Ash.Seed.update!(transfer, %{delegation_id: trip.id, delegation_payment: :advance})
    removed = open_plan(conn, owner, "disconnect_transaction_delegation", %{id: transfer.id})

    for value <- ["Wyjazd do klienta", "Anna Nowak", "12-13.01.2026", "Zaliczka"],
        do: assert(has_element?(removed.view, "#{removed.id} del", value))

    assert has_element?(removed.view, "#{removed.id} button[phx-click='approve']:not([disabled])")
  end

  test "a business trip card shows the amount the trip expects and by how much the transfer differs",
       %{conn: conn} do
    owner = trip_owner()
    trip = seed_trip(owner)
    [expected, difference] = for amount <- [500, 200], do: to_string(Money.new!(:PLN, amount))

    exact = open_trip_plan(conn, owner, seed_transfer(owner, -500), trip.id)
    assert has_element?(exact.view, "#{exact.id} dl > div:nth-of-type(5) ins", expected)
    refute has_element?(exact.view, exact.id, "Różnica względem przelewu")

    lower = open_trip_plan(conn, owner, seed_transfer(owner, -300), trip.id)
    assert has_element?(lower.view, "#{lower.id} dl > div:nth-of-type(5) ins", expected)
    assert has_element?(lower.view, lower.id, "Różnica względem przelewu: #{difference}")
    assert has_element?(lower.view, "#{lower.id} button[phx-click='approve']:not([disabled])")
  end

  test "a business trip card the assignment is certain to refuse says why and is not approvable",
       %{conn: conn} do
    owner = trip_owner()
    [transfer, paying] = for _transfer <- 1..2, do: seed_transfer(owner, -500)
    trip = seed_trip(owner)

    other =
      seed_trip(owner, %{title: "Targi", start_date: ~D[2026-01-19], end_date: ~D[2026-01-20]})

    planned = seed_trip(owner, %{status: :pending})
    Ash.Seed.update!(paying, %{delegation_id: trip.id, delegation_payment: :advance})

    for {transfer, trip, reason} <- [
          {transfer, trip, "Another transaction already pays this part of the business trip."},
          {paying, other, "The transaction is already matched. Unlink it first."},
          {transfer, planned, "The business trip does not expect such a transfer."}
        ] do
      card = open_trip_plan(conn, owner, transfer, trip.id)
      assert has_element?(card.view, "#{card.id} [data-refusal]", translated(reason))
      refute has_element?(card.view, "#{card.id} button[phx-click='approve']")
      # The card still says which trip it is about.
      assert has_element?(card.view, "#{card.id} ins", trip.title)
    end
  end

  test "a business trip card that would change nothing says how things stand", %{conn: conn} do
    owner = trip_owner()
    transfer = seed_transfer(owner, -500)
    trip = seed_trip(owner)

    disconnect = open_plan(conn, owner, "disconnect_transaction_delegation", %{id: transfer.id})

    assert_changes_nothing(
      disconnect,
      "The transfer is not assigned to any business trip. Reject this proposal."
    )

    Ash.Seed.update!(transfer, %{delegation_id: trip.id, delegation_payment: :advance})
    connect = open_trip_plan(conn, owner, transfer, trip.id)

    assert_changes_nothing(
      connect,
      "The transfer is already assigned to this business trip. Reject this proposal."
    )
  end

  test "the card of a refused match shows the invoice and the transfer, and only a call that changes something is approved",
       %{
         conn: conn
       } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id

    transfer =
      Ash.Seed.seed!(Transaction, %{
        organization_id: organization_id,
        bank_account_id: bank_account_fixture!(owner).id,
        creditor_name: "Drukarnia Wzór",
        amount: Money.new!(:PLN, -100),
        booking_date: ~D[2026-01-10],
        value_date: ~D[2026-01-10]
      })

    cost =
      Ash.Seed.seed!(CostInvoice, %{
        organization_id: organization_id,
        invoice_identifier: "FV/7/2026",
        issue_date: ~D[2026-01-05],
        due_date: ~D[2026-01-15],
        seller_display_name: "Acme Sp. z o.o.",
        amount: Money.new!(:PLN, -100)
      })

    sale =
      seed_draft(Scope.new!(owner, organization_id), %{invoice_number: "12/2026"})

    scope = Scope.new!(owner, organization_id)

    open = fn name, invoice ->
      open_plan(conn, owner, name, %{
        input: %{invoice_id: invoice.id, transaction_id: transfer.id}
      })
    end

    approvable = fn plan, number ->
      assert has_element?(plan.view, plan.id, number)
      assert has_element?(plan.view, plan.id, "Drukarnia Wzór")
      assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    end

    refused = fn plan ->
      assert has_element?(plan.view, "#{plan.id} [data-refusal]")
      refute has_element?(plan.view, "#{plan.id} [data-refusal]", "To niczego nie zmienia")
      refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']")
    end

    for {invoice, number} <- [{cost, "FV/7/2026"}, {sale, "12/2026"}] do
      assert_changes_nothing(
        open.("restore_payment_match", invoice),
        "This pair is not marked as not matching, so nothing would change. Reject this proposal."
      )

      approvable.(open.("refuse_payment_match", invoice), number)

      {:ok, _pair} = Invoicing.refuse_payment_match(invoice.id, transfer.id, scope: scope)

      assert_changes_nothing(
        open.("refuse_payment_match", invoice),
        "This pair is already marked as not matching, so nothing would change. Reject this proposal."
      )

      approvable.(open.("restore_payment_match", invoice), number)
      {:ok, _pair} = Invoicing.restore_payment_match(invoice.id, transfer.id, scope: scope)
    end

    Invoicing.connect_cost_invoice_transactions!(cost, [transfer.id], scope: scope)
    refused.(open.("refuse_payment_match", cost))

    # Unlinking is remembered on its own, and the tool cannot take that back.
    Invoicing.disconnect_cost_invoice_transactions!(cost, [transfer.id], scope: scope)
    refused.(open.("restore_payment_match", cost))

    # An invoice paid on issue is linked to its transfer through the payment it expects.
    expected =
      Finances.create_expected_transaction!(
        %{
          date: ~D[2026-01-10],
          amount: Money.new!(:PLN, -100),
          description: "12/2026",
          sales_invoice_ids: [sale.id]
        },
        scope: scope
      )

    Finances.connect_expected_transaction_transactions!(expected, [transfer.id], scope: scope)
    refused.(open.("refuse_payment_match", sale))
  end

  test "the card of a refused match says what the approval does, in place of naming the changes above",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    transfer = seed_transfer(owner, 100)
    invoice = seed_draft(scope, %{invoice_number: "12/2026"})

    says = fn name, effect ->
      plan =
        open_plan(conn, owner, name, %{
          input: %{invoice_id: invoice.id, transaction_id: transfer.id}
        })

      assert has_element?(plan.view, "#{plan.id} [data-warning]", translated(effect))
      refute has_element?(plan.view, plan.id, "zmiany wymienione powyżej")
    end

    says.(
      "refuse_payment_match",
      "Firmowid will no longer link or propose this pair. The invoice and the transfer still wait to be settled."
    )

    {:ok, _pair} = Invoicing.refuse_payment_match(invoice.id, transfer.id, scope: scope)
    says.("restore_payment_match", "Firmowid will be able to propose and link this pair again.")

    # Other cards list what they change.
    note =
      open_plan(conn, owner, "update_transaction_internal_note", %{
        id: transfer.id,
        input: %{internal_note: "Druk"}
      })

    assert has_element?(note.view, note.id, "zmiany wymienione powyżej")
  end

  test "a card that forgets notes, alone or among other changes, names the button for it", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    conversation =
      seed_conversation(scope, owner, :idle, [{:user, [%{"type" => "text", "text" => "Notuj."}]}])

    note =
      Ash.Seed.seed!(Note, %{
        user_id: owner.id,
        organization_id: scope.tenant,
        conversation_id: conversation.id,
        text: "Faktury wysyłamy w piątki.",
        kind: :arrangement,
        level: 0,
        first_at: DateTime.utc_now(),
        last_at: DateTime.utc_now()
      })

    forget = {"forget_notes", %{note_ids: [note.id]}}
    alone = open_plan(conn, owner, [forget])

    assert has_element?(
             alone.view,
             "#{alone.id} [data-plan-approve][data-variant='destructive']",
             "Zapomnij"
           )

    expected = %{
      date: "2026-11-20",
      amount: %{amount: "-1", currency: "PLN"},
      description: "Czynsz"
    }

    mixed = open_plan(conn, owner, [forget, {"create_expected_transaction", %{input: expected}}])

    assert has_element?(
             mixed.view,
             "#{mixed.id} [data-plan-approve][data-variant='destructive']",
             "Zatwierdź"
           )
  end

  test "a cost invoice card shows the skip, and a delete card for one from KSeF why it is refused",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    invoice =
      Ash.Seed.seed!(CostInvoice, %{
        organization_id: owner.member.organization_id,
        invoice_identifier: "FV/7/2026",
        issue_date: ~D[2026-01-05],
        due_date: ~D[2026-01-15],
        seller_display_name: "Acme Sp. z o.o.",
        amount: Money.new!(:PLN, -100),
        ksef_number: "KSEF-7"
      })

    skipped = open_plan(conn, owner, "skip_cost_invoice", %{id: invoice.id})
    assert has_element?(skipped.view, skipped.id, "Acme Sp. z o.o.")
    assert has_element?(skipped.view, "#{skipped.id} del", "Czeka na dopasowanie")
    assert has_element?(skipped.view, "#{skipped.id} ins", "Pomijana")
    assert has_element?(skipped.view, "#{skipped.id} [data-plan-approve][data-variant='special']")
    assert has_element?(skipped.view, "#{skipped.id} button[phx-click='approve']:not([disabled])")

    deleted = open_plan(conn, owner, "delete_cost_invoice", %{id: invoice.id})
    assert has_element?(deleted.view, "#{deleted.id} [data-refusal]")
    refute has_element?(deleted.view, "#{deleted.id} [data-warning]")
    refute has_element?(deleted.view, "#{deleted.id} button[phx-click='approve']:not([disabled])")
  end

  test "a card of old costs in the inbox carries the explanation and only the costs still there",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    [waiting, gone] =
      for number <- ["FV/WAITS", "FV/GONE"] do
        Ash.Seed.seed!(CostInvoice, %{
          organization_id: scope.tenant,
          invoice_identifier: number,
          issue_date: ~D[2026-01-05],
          due_date: ~D[2026-01-15],
          seller_display_name: "Acme Sp. z o.o.",
          amount: Money.new!(:PLN, -100),
          payment_method: :bank_transfer
        })
      end

    Core.snooze_inbox_item!("overdue-cost-#{gone.id}", nil, scope: scope)
    refs = Enum.map([waiting, gone], &String.slice(&1.id, -8, 8))
    input = %{refs: refs, explanation: "Te koszty przyszły już po terminie."}

    plan = open_plan(conn, owner, "skip_overdue_costs", %{input: input})
    assert render(plan.view) =~ "Te koszty przyszły już po terminie."
    assert has_element?(plan.view, plan.id, "FV/WAITS")
    refute has_element?(plan.view, plan.id, "FV/GONE")
    assert has_element?(plan.view, "#{plan.id} [data-warning]", "rozliczone poza systemem")
    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")

    # A cost no longer there, and a call the action would refuse.
    for refused <- [%{input | refs: tl(refs)}, Map.delete(input, :explanation)] do
      plan = open_plan(conn, owner, "skip_overdue_costs", %{input: refused})
      refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    end

    # Nor may someone whose role was lowered while the plan waited.
    invoicing = user_fixture(%{organization_id: scope.tenant, role: :invoicing})
    plan = open_plan(conn, invoicing, "skip_overdue_costs", %{input: input})
    refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
  end

  test "a client link card says what the link does, and what turning it off breaks", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    invoice =
      owner
      |> Scope.new!(owner.member.organization_id)
      |> seed_draft(%{invoice_number: "FV/8/2026"})

    input = %{input: %{invoice_id: invoice.id}}
    none = open_plan(conn, owner, "revoke_sales_invoice_client_link", input)
    assert has_element?(none.view, "#{none.id} [data-refusal]")

    created = open_plan(conn, owner, "create_sales_invoice_client_link", input)
    assert has_element?(created.view, created.id, "bez logowania")
    assert has_element?(created.view, "#{created.id} button[phx-click='approve']:not([disabled])")

    {:ok, _url} =
      SalesInvoiceSharing.get_share_url_for_sales_invoice(
        invoice,
        Scope.new!(owner, invoice.organization_id)
      )

    correction =
      owner
      |> Scope.new!(invoice.organization_id)
      |> seed_draft(%{
        invoice_number: "KOR/1/2026",
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id
      })

    # The link belongs to the corrected invoice, so the card of a correction names both.
    revoked =
      open_plan(conn, owner, "revoke_sales_invoice_client_link", %{
        input: %{invoice_id: correction.id}
      })

    assert has_element?(revoked.view, revoked.id, "KOR/1/2026")
    assert has_element?(revoked.view, revoked.id, "FV/8/2026")
    assert has_element?(revoked.view, "#{revoked.id} [data-warning]")
    assert has_element?(revoked.view, "#{revoked.id} button[phx-click='approve']:not([disabled])")

    deleted = open_plan(conn, owner, "delete_sales_invoice_draft", %{id: invoice.id})
    assert has_element?(deleted.view, "#{deleted.id} [data-refusal]")
    refute has_element?(deleted.view, "#{deleted.id} button[phx-click='approve']:not([disabled])")
  end

  test "a new counterparty's card names the saved ones it may duplicate and refuses the same tax ID",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    saved =
      Invoicing.create_counterparty!(
        %{country: "PL", full_name: "Acme Sp. z o.o.", tax_id: "1234563218"},
        scope: scope
      )

    Invoicing.archive_counterparty!(saved, scope: scope)

    similar =
      open_plan(conn, owner, "create_counterparty", %{
        input: %{
          country: "PL",
          type: nil,
          full_name: "ACME spółka z ograniczoną odpowiedzialnością",
          tax_id: "1111111111"
        }
      })

    assert has_element?(similar.view, "#{similar.id} ins", "1111111111")

    assert has_element?(
             similar.view,
             "#{similar.id} [data-warning]",
             "Acme Sp. z o.o. (1234563218"
           )

    assert has_element?(similar.view, "#{similar.id} button[phx-click='approve']:not([disabled])")

    same =
      open_plan(conn, owner, "create_counterparty", %{
        input: %{country: "PL", full_name: "Zupełnie inna nazwa", tax_id: "PL 123-456-32-18"}
      })

    assert has_element?(same.view, "#{same.id} [data-refusal]", "Acme Sp. z o.o.")
    refute has_element?(same.view, "#{same.id} button[phx-click='approve']:not([disabled])")
  end

  test "a card shows a value that stays the same once, without marks", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    transfer =
      Ash.Seed.seed!(Transaction, %{
        organization_id: owner.member.organization_id,
        bank_account_id: bank_account_fixture!(owner).id,
        amount: Money.new!(:PLN, -100),
        booking_date: LocalDate.today(),
        value_date: LocalDate.today(),
        internal_note: "Druk"
      })

    same =
      open_plan(conn, owner, "update_transaction_internal_note", %{
        id: transfer.id,
        input: %{internal_note: "Druk"}
      })

    refute has_element?(same.view, "#{same.id} dd del", "Druk")
    refute has_element?(same.view, "#{same.id} dd svg")
    assert has_element?(same.view, "#{same.id} dd", ~r/\A\s*Druk\s*\z/)
  end

  test "a draft card names both sides of a flag the edit turns off", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    draft = seed_draft(Scope.new!(owner, owner.member.organization_id), %{is_cash_account: true})

    plan =
      open_plan(conn, owner, "update_sales_invoice_draft", %{
        id: draft.id,
        input: %{is_cash_account: false}
      })

    assert has_element?(plan.view, "#{plan.id} dt", "Metoda kasowa")
    assert has_element?(plan.view, "#{plan.id} dd del", "Tak")
    assert has_element?(plan.view, "#{plan.id} dd ins", "Nie")
  end

  test "a counterparty's card shows only what changes and why a change is refused", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    counterparty =
      Invoicing.create_counterparty!(
        %{
          country: "PL",
          full_name: "Acme Sp. z o.o.",
          tax_id: "1234563218",
          email: "biuro@example.com"
        },
        scope: scope
      )

    edit = fn field, value ->
      open_plan(conn, owner, "edit_counterparty", %{
        id: counterparty.id,
        input: %{changes: [%{field: field, value: value}]}
      })
    end

    cleared = edit.("email", nil)
    assert has_element?(cleared.view, "#{cleared.id} del", "biuro@example.com")
    refute has_element?(cleared.view, "#{cleared.id} del", "1234563218")
    assert has_element?(cleared.view, "#{cleared.id} button[phx-click='approve']:not([disabled])")

    # A removed value is only struck through, one set where there was none stands alone, and only a
    # changed one follows the old one.
    refute has_element?(cleared.view, "#{cleared.id} dd svg")

    set = edit.("phone", "600 100 200")
    assert has_element?(set.view, "#{set.id} dd", ~r/\A\s*600 100 200\s*\z/)
    refute has_element?(set.view, "#{set.id} dd svg")

    changed = edit.("email", "faktury@example.com")
    assert has_element?(changed.view, "#{changed.id} del", "biuro@example.com")
    assert has_element?(changed.view, "#{changed.id} dd svg")
    assert has_element?(changed.view, "#{changed.id} ins", "faktury@example.com")

    for {field, value, reason} <- [
          {"tax_id", "1234567890", "NIP"},
          {"country", "DE", "999999999"},
          {"email", "biuro@example.com", ""}
        ] do
      refused = edit.(field, value)
      assert has_element?(refused.view, "#{refused.id} [data-refusal]", reason)

      refute has_element?(
               refused.view,
               "#{refused.id} button[phx-click='approve']:not([disabled])"
             )
    end

    # Clearing a flag turns it off, which has a name of its own.
    Ash.Seed.update!(counterparty, %{is_different_mail_address: true})
    unset = edit.("is_different_mail_address", nil)
    assert has_element?(unset.view, "#{unset.id} dt", "Inny adres korespondencyjny")
    assert has_element?(unset.view, "#{unset.id} dd ins", "Nie")
  end

  test "a third party's card names the role as the invoice form does and what a removal leaves",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    buyer =
      Invoicing.create_counterparty!(%{country: "DE", full_name: "Nabywca GmbH"}, scope: scope)

    party =
      Invoicing.create_counterparty!(%{country: "DE", full_name: "Magazyn GmbH"}, scope: scope)

    relation =
      Invoicing.create_counterparty_third_party!(
        %{buyer_id: buyer.id, party_id: party.id, role: :recipient, is_default: true},
        scope: scope
      )

    edited =
      open_plan(conn, owner, "edit_counterparty_third_party", %{
        id: relation.id,
        input: %{
          changes: [
            %{field: "role", value: "other"},
            %{field: "role_description", value: "Odbiorca"},
            %{field: "is_default", value: "false"}
          ]
        }
      })

    assert has_element?(edited.view, "#{edited.id} del", ThirdPartyRoles.label(:branch))
    assert has_element?(edited.view, "#{edited.id} ins", ThirdPartyRoles.label(:other_recipient))
    assert has_element?(edited.view, "#{edited.id} ins", "Nie")

    removed = open_plan(conn, owner, "delete_counterparty_third_party", %{id: relation.id})
    assert has_element?(removed.view, removed.id, "Nabywca GmbH")
    assert has_element?(removed.view, "#{removed.id} [data-warning]")

    repeated =
      open_plan(conn, owner, "create_counterparty_third_party", %{
        input: %{buyer_id: buyer.id, party_id: party.id, role: "recipient"}
      })

    assert has_element?(repeated.view, "#{repeated.id} [data-refusal]")
  end

  test "a role card shows both roles, and an own, the owner's or an unchanged role cannot be approved",
       %{
         conn: conn
       } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    admin = user_in_org_fixture(owner.member.organization_id, %{role: :admin})
    employee = user_in_org_fixture(owner.member.organization_id, %{name: "Jan Kowalski"})

    change =
      &open_plan(conn, admin, "change_member_role", %{id: &1.member.id, input: %{role: &2}})

    changed = change.(employee, "invoicing")
    assert has_element?(changed.view, changed.id, "Jan Kowalski")
    assert has_element?(changed.view, "#{changed.id} del", UserRole.label(:employee))
    assert has_element?(changed.view, "#{changed.id} ins", UserRole.label(:invoicing))
    assert has_element?(changed.view, "#{changed.id} ins", UserRole.description(:invoicing))
    assert has_element?(changed.view, "#{changed.id} button[phx-click='approve']:not([disabled])")

    for {person, role} <- [{employee, "employee"}, {admin, "employee"}, {owner, "employee"}] do
      refused = change.(person, role)
      assert has_element?(refused.view, "#{refused.id} [data-refusal]")

      refute has_element?(
               refused.view,
               "#{refused.id} button[phx-click='approve']:not([disabled])"
             )
    end

    unknown = change.(employee, "owner")
    refute has_element?(unknown.view, "#{unknown.id} button[phx-click='approve']:not([disabled])")
  end

  test "an archive card says what is lost, and only an archived person can be restored", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    employee = user_in_org_fixture(owner.member.organization_id)
    arguments = %{id: employee.member.id}

    archive = open_plan(conn, owner, "archive_member", arguments)
    assert has_element?(archive.view, "#{archive.id} [data-warning]")
    assert has_element?(archive.view, "#{archive.id} button[phx-click='approve']:not([disabled])")

    assert has_element?(
             archive.view,
             "#{archive.id} [data-plan-approve][data-variant='destructive']",
             "Zatwierdź"
           )

    active = open_plan(conn, owner, "restore_member", arguments)
    refute has_element?(active.view, "#{active.id} button[phx-click='approve']:not([disabled])")

    Core.archive_member!(employee.member, scope: Scope.new!(owner, owner.member.organization_id))
    restore = open_plan(conn, owner, "restore_member", arguments)
    assert has_element?(restore.view, "#{restore.id} ins", UserRole.label(:employee))
    assert has_element?(restore.view, "#{restore.id} button[phx-click='approve']:not([disabled])")
  end

  test "a leave card shows the admin the reason and the note, and refuses what cannot be decided",
       %{
         conn: conn
       } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    employee = user_in_org_fixture(owner.member.organization_id, %{name: "Jan Kowalski"})

    seed = fn category, status, starts_on ->
      Ash.Seed.seed!(
        LeaveRequest,
        %{
          member_id: employee.member.id,
          starts_on: starts_on,
          ends_on: starts_on,
          category: category,
          reason: :rest,
          status: status,
          note: "Wyjazd w góry"
        },
        tenant: owner.member.organization_id
      )
    end

    pending = seed.(:leave, :pending, ~D[2030-01-07])
    absence = seed.(:absence, :pending, ~D[2030-01-08])
    decided = seed.(:leave, :accepted, ~D[2030-01-09])

    for tool <- ["accept_leave_request", "decline_leave_request"] do
      plan = open_plan(conn, owner, tool, %{id: pending.id})
      assert has_element?(plan.view, plan.id, "Jan Kowalski")
      assert has_element?(plan.view, "#{plan.id} ins", "07.01.2030")
      assert has_element?(plan.view, "#{plan.id} ins", LeavePresentation.reason_label(:rest))
      assert has_element?(plan.view, "#{plan.id} ins", "Wyjazd w góry")
      assert has_element?(plan.view, "#{plan.id} [data-warning]")
      assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    end

    # Another admin decides while the card is open.
    open = open_plan(conn, owner, "decline_leave_request", %{id: pending.id})
    scope = Scope.new!(owner, owner.member.organization_id)
    Timetracker.accept_leave_request!(pending.id, scope: scope)
    open.view |> element("#{open.id} button[phx-click='approve']") |> render_click()

    assert has_element?(
             open.view,
             "#{open.id} [data-refusal]",
             "Ten wniosek został już rozpatrzony."
           )

    refute has_element?(open.view, "#{open.id} button[phx-click='approve']")

    # The button is gone, and a confirmation sent anyway approves nothing.
    "#assistant-plan-" <> version = open.id

    render_click(open.view, "approve", %{
      "version" => version,
      "conversation-id" => open.conversation_id
    })

    assert %{status: :awaiting_approval, approvals: approvals} =
             Assistant.get_conversation!(open.conversation_id, scope: scope)

    assert approvals == %{}

    for {tool, request} <- [
          {"decline_leave_request", absence},
          {"decline_leave_request", decided},
          {"accept_leave_request", decided}
        ] do
      refused = open_plan(conn, owner, tool, %{id: request.id})
      assert has_element?(refused.view, "#{refused.id} [data-refusal]")

      refute has_element?(
               refused.view,
               "#{refused.id} button[phx-click='approve']:not([disabled])"
             )
    end
  end

  test "a Stripe invoice card shows the payment and warns about KSeF and the e-mail", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    seed = fn status, error ->
      Ash.Seed.seed!(
        StripePayment,
        %{
          payment_intent_id: "pi_test_#{status}",
          paid_at: ~U[2026-12-01 10:00:00Z],
          amount: Decimal.new("123.00"),
          currency: "PLN",
          status: status,
          error: error
        },
        tenant: owner.member.organization_id
      )
    end

    failed =
      open_plan(conn, owner, "request_stripe_invoice", %{
        id: seed.(:failed, "No such customer").id
      })

    assert has_element?(failed.view, "#{failed.id} ins", "123")
    assert has_element?(failed.view, "#{failed.id} del", "No such customer")
    assert has_element?(failed.view, "#{failed.id} [data-warning]", "KSeF")
    assert has_element?(failed.view, "#{failed.id} button[phx-click='approve']:not([disabled])")

    for status <- [:pending, :invoiced, :untaxed] do
      refused = open_plan(conn, owner, "request_stripe_invoice", %{id: seed.(status, nil).id})
      assert has_element?(refused.view, "#{refused.id} [data-refusal]")

      refute has_element?(
               refused.view,
               "#{refused.id} button[phx-click='approve']:not([disabled])"
             )
    end
  end

  test "a tax card shows only what changes, who leaves the year, and why it cannot be saved", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    [second, third] = for _ <- 1..2, do: user_in_org_fixture(scope.tenant)

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Core.update_organization!(%{legal_form: :civil_partnership, is_vat_payer: true},
      scope: scope
    )

    partner = fn user, share ->
      %{
        member_id: user.member.id,
        profit_share: share,
        income_tax: :flat_tax,
        lump_sum_rate: nil,
        pit_advances: :monthly,
        social_insurance: :full,
        voluntary_sickness: false
      }
    end

    input = %{
      year: 2030,
      vat_period: :monthly,
      cit_rate: nil,
      cit_advances: nil,
      accident_insurance_rate: "1.67",
      partners: [partner.(owner, 60), partner.(second, 40)]
    }

    approvable? = &has_element?(&1.view, "#{&1.id} button[phx-click='approve']:not([disabled])")

    created = open_plan(conn, owner, "create_tax_year", %{input: input})
    assert has_element?(created.view, "#{created.id} ins", "2030")
    assert has_element?(created.view, "#{created.id} ins", "60%")
    assert has_element?(created.view, "#{created.id} [data-warning]")
    assert approvable?.(created)

    year = Taxes.create_tax_year!(input, scope: scope)

    update =
      &open_plan(conn, owner, "update_tax_year", %{id: year.id, input: Map.delete(&1, :year)})

    leaving = Core.get_member!(second.member.id, scope: scope, load: [:display_name])

    # The second partner leaves and the third takes the share over.
    replaced = update.(%{input | partners: [partner.(owner, 60), partner.(third, 40)]})
    assert has_element?(replaced.view, "#{replaced.id} dt", leaving.display_name)
    refute has_element?(replaced.view, "#{replaced.id} ins", "60%")
    assert approvable?.(replaced)

    refused = [
      open_plan(conn, owner, "create_tax_year", %{input: input}),
      update.(input),
      update.(%{input | partners: [partner.(owner, 60), partner.(second, 30)]}),
      update.(%{input | partners: [partner.(owner, 100)]}),
      update.(%{input | cit_rate: :reduced})
    ]

    for plan <- refused do
      assert has_element?(plan.view, "#{plan.id} [data-refusal]")
      refute approvable?.(plan)
    end

    # Saving matches a partner by its own id first, so the card would show another change than it makes.
    %{partners: partners} = Taxes.get_tax_year!(2030, scope: scope, load: [:partners])
    %{id: other_id} = Enum.find(partners, &(&1.member_id == second.member.id))
    mismatched = Map.put(partner.(third, 40), :id, other_id)

    for partners <- [
          [partner.(owner, 60), mismatched],
          [%{member_id: "x"}],
          [partner.(owner, 50), partner.(owner, 50)],
          nil
        ] do
      refute approvable?.(update.(%{input | partners: partners}))
    end
  end

  test "an invitation's code is on the page for the admin, never in the conversation", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    admin = user_in_org_fixture(owner.member.organization_id, %{role: :admin})
    scope = Scope.new!(admin, admin.member.organization_id)
    plan = open_plan(conn, admin, "create_organization_invite", %{input: %{role: "accountant"}})
    assert has_element?(plan.view, "#{plan.id} ins", UserRole.description(:accountant))
    assert has_element?(plan.view, "#{plan.id} [data-warning]")

    tool = Enum.find(ToolPolicy.tools(scope), &(&1.name == :create_organization_invite))

    {:ok, result, _raw} =
      AshAi.Tools.execute(tool, %{"input" => %{"role" => "accountant"}}, %{
        actor: scope.actor,
        tenant: scope.tenant
      })

    [invite] = Core.list_invites!(scope: scope)

    call = %{
      "type" => "tool_call",
      "id" => "invite",
      "name" => "create_organization_invite",
      "arguments" => "{}"
    }

    answer = %{"type" => "tool_result", "id" => "invite", "content" => result}

    conversation =
      seed_conversation(scope, admin, :idle, [
        {:user, [%{"type" => "text", "text" => "Zaproś księgową."}]},
        {:assistant, [call]},
        {:tool, [answer]}
      ])

    messages =
      Assistant.list_messages!(%{conversation_id: conversation.id}, scope: scope, page: false)

    refute inspect(Transcript.messages(%{conversation | messages: messages}), limit: :infinity) =~
             invite.invite_code

    view = open_assistant(conn, admin)
    link = "/rejestracja/zespol?#{URI.encode_query(kod: invite.invite_code)}"

    assert has_element?(
             view,
             "#assistant-invite-code-invite[data-copy-text='#{invite.invite_code}']"
           )

    assert has_element?(view, "#assistant-invite-link-invite[data-copy-text$='#{link}']")

    # The code is read again with the user's current access.
    Core.update_member_role!(admin.member, %{role: :accountant}, scope: Scope.new!(owner, scope.tenant))

    refute conn |> open_assistant(admin) |> render() =~ invite.invite_code

    # Also on a page that was open before the change.
    send(view.pid, {:assistant_updated, conversation.id})
    assert has_element?(view, "#assistant-panel")
    refute render(view) =~ invite.invite_code

    Core.update_member_role!(admin.member, %{role: :admin}, scope: Scope.new!(owner, scope.tenant))

    Core.destroy_invite!(invite, scope: scope)
    deleted = open_assistant(conn, admin)
    assert has_element?(deleted, "#assistant-invite-invite")
    refute has_element?(deleted, "#assistant-invite-code-invite")
  end

  test "a project's card names its client and people, and refuses a taken name and people who left",
       %{
         conn: conn
       } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id
    scope = Scope.new!(owner, organization_id)

    client =
      Invoicing.create_counterparty!(%{country: "DE", full_name: "Acme GmbH"}, scope: scope)

    saved = Project.create!(%{name: "Sklep", member_ids: [owner.member.id]}, scope: scope)
    person = user_in_org_fixture(organization_id, %{role: :employee, name: "Jan Testowy"}).member
    TagDefinition.create_tag_definition!(%{name: "Szkolenia"}, scope: scope)

    create = fn input ->
      open_plan(conn, owner, "create_project", %{
        input: Map.merge(%{name: "Aplikacja", counterparty_id: nil, member_ids: nil}, input)
      })
    end

    added = create.(%{counterparty_id: client.id, member_ids: [person.id]})
    assert has_element?(added.view, "#{added.id} ins", "Aplikacja")
    assert has_element?(added.view, "#{added.id} ins", "Acme GmbH")

    assert has_element?(
             added.view,
             "#{added.id} ins",
             Core.get_member!(person.id, scope: scope, load: [:display_name]).display_name
           )

    assert has_element?(added.view, "#{added.id} button[phx-click='approve']:not([disabled])")

    for name <- ["Sklep", "Szkolenia"] do
      refused = create.(%{name: name})
      assert has_element?(refused.view, "#{refused.id} [data-refusal]")

      refute has_element?(
               refused.view,
               "#{refused.id} button[phx-click='approve']:not([disabled])"
             )
    end

    # The tag got another category's name, which an edit of the client alone does not touch.
    tag = TagDefinition.get_tag_definition!(saved.tag_definition_id, scope: scope)
    TagDefinition.update_tag_definition!(tag, %{name: "Sklep dawny"}, scope: scope)
    TagDefinition.create_tag_definition!(%{name: "Sklep"}, scope: scope)

    client_only =
      open_plan(conn, owner, "edit_project", %{
        id: saved.id,
        input: %{changes: [%{field: "counterparty_id", value: client.id}]}
      })

    assert has_element?(
             client_only.view,
             "#{client_only.id} button[phx-click='approve']:not([disabled])"
           )

    removed =
      open_plan(conn, owner, "remove_project_members", %{
        id: saved.id,
        input: %{member_ids: [owner.member.id]}
      })

    assert has_element?(removed.view, removed.id, "Sklep")
    assert has_element?(removed.view, "#{removed.id} del")

    Core.archive_member!(person, scope: scope)

    former =
      open_plan(conn, owner, "add_project_members", %{
        id: saved.id,
        input: %{member_ids: [person.id]}
      })

    assert has_element?(former.view, "#{former.id} [data-refusal]")
  end

  test "a counterparty's category card shows the decision it replaces, and refuses one that saves nothing",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    today = LocalDate.today()

    transfer = fn name, skip_invoicing? ->
      Ash.Seed.seed!(
        Transaction,
        %{
          bank_account_id: bank_account_fixture!(owner).id,
          amount: Money.new!(:PLN, "-500.00"),
          booking_date: today,
          value_date: today,
          creditor_name: name,
          skip_invoicing: skip_invoicing?
        },
        tenant: owner.member.organization_id
      )
    end

    transfer.("Acme Software", true)

    confirm = fn name, category ->
      open_plan(conn, owner, "confirm_counterparty_categories", %{
        input: %{
          categories: [%{side: "expenses", counterparty_name: name, category: category}]
        }
      })
    end

    first = confirm.("Acme Software", "software")
    assert has_element?(first.view, first.id, "Acme Software · Koszty")
    assert has_element?(first.view, "#{first.id} ins", "Oprogramowanie i IT")
    assert has_element?(first.view, "#{first.id} button[phx-click='approve']:not([disabled])")

    CounterpartyCategory.confirm_counterparties!(
      [%{side: :expenses, counterparty_name: "Acme Software", category: :software}],
      scope: Scope.new!(owner, owner.member.organization_id)
    )

    changed = confirm.("Acme Software", "marketing")
    assert has_element?(changed.view, "#{changed.id} del", "Oprogramowanie i IT")
    assert has_element?(changed.view, "#{changed.id} ins", "Marketing")

    for {name, category} <- [
          {"Acme Software", "software"},
          {"Acme Software", "sales"},
          {"Nieznana Firma", "software"}
        ] do
      refused = confirm.(name, category)
      assert has_element?(refused.view, "#{refused.id} [data-refusal]")

      refute has_element?(
               refused.view,
               "#{refused.id} button[phx-click='approve']:not([disabled])"
             )
    end

    forgotten =
      open_plan(conn, owner, "forget_counterparty_categories", %{
        input: %{counterparties: [%{side: "expenses", counterparty_name: "Acme Software"}]}
      })

    assert has_element?(forgotten.view, "#{forgotten.id} del", "Oprogramowanie i IT")
    assert has_element?(forgotten.view, "#{forgotten.id} ins", "Bez kategorii")

    assert has_element?(
             forgotten.view,
             "#{forgotten.id} [data-plan-approve][data-variant='special']",
             "Cofnij"
           )

    # A paid invoice under another name joins it by the tax number, so the decision lacks that name.
    for name <- ["Acme Software", "Nowa Nazwa"] do
      invoice =
        Ash.Seed.seed!(CostInvoice, %{
          seller: name,
          seller_display_name: name,
          seller_nip: "1234567890",
          invoice_identifier: "FV/#{name}",
          sale_date: today,
          issue_date: today,
          amount: Money.new!(:PLN, "-100.00"),
          organization_id: owner.member.organization_id
        })

      Ash.Seed.seed!(CostInvoiceTransaction, %{
        cost_invoice_id: invoice.id,
        transaction_id: transfer.(name, false).id,
        organization_id: owner.member.organization_id
      })
    end

    renamed = confirm.("Acme Software", "software")
    assert has_element?(renamed.view, renamed.id, "Nowa Nazwa · Koszty")
    refute has_element?(renamed.view, renamed.id, "Acme Software")
    assert has_element?(renamed.view, "#{renamed.id} button[phx-click='approve']:not([disabled])")
  end

  test "an analysis category's card refuses a taken name and a project's category", %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    project = Project.create!(%{name: "Sklep"}, scope: scope)
    tag = TagDefinition.create_category!(%{name: "Szkolenia", overhead: false}, scope: scope)

    added =
      open_plan(conn, owner, "create_analysis_tag", %{input: %{name: "Marketing", overhead: true}})

    assert has_element?(added.view, "#{added.id} ins", "Marketing")
    assert has_element?(added.view, "#{added.id} ins", "Funkcja firmy")

    overhead =
      open_plan(conn, owner, "set_analysis_tag_overhead", %{id: tag.id, input: %{overhead: true}})

    assert has_element?(overhead.view, overhead.id, "Szkolenia")
    assert has_element?(overhead.view, "#{overhead.id} ins", "Funkcja firmy")

    for {name, arguments} <- [
          {"create_analysis_tag", %{input: %{name: "Sklep", overhead: false}}},
          {"rename_analysis_tag", %{id: tag.id, input: %{name: "Sklep"}}},
          {"rename_analysis_tag", %{id: tag.id, input: %{name: "Szkolenia"}}},
          {"rename_analysis_tag", %{id: project.tag_definition_id, input: %{name: "Inny"}}}
        ] do
      refused = open_plan(conn, owner, name, arguments)
      assert has_element?(refused.view, "#{refused.id} [data-refusal]")

      refute has_element?(
               refused.view,
               "#{refused.id} button[phx-click='approve']:not([disabled])"
             )
    end

    unknown =
      open_plan(conn, owner, "rename_analysis_tag", %{
        id: Ash.UUIDv7.generate(),
        input: %{name: "Inny"}
      })

    assert has_element?(unknown.view, unknown.id)

    refute has_element?(
             unknown.view,
             "#{unknown.id} button[phx-click='approve']:not([disabled])"
           )
  end

  test "the card of an invoice e-mail shows who gets it and that it was sent before", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})

    invoice =
      owner
      |> Scope.new!(owner.member.organization_id)
      |> seed_draft(%{
        invoice_number: "FV/8/2026",
        ksef_number: "KSEF-1",
        buyer_email: "client@example.com"
      })

    seed_email_delivery!(invoice, %{
      delivery_type: :basic,
      status: :sent,
      sent_at: ~U[2026-01-05 10:00:00Z],
      recipient_email: "first@example.com"
    })

    plan =
      open_plan(conn, owner, "send_sales_invoice_email", %{
        input: %{invoice_id: invoice.id, recipient_email: "client@example.com"}
      })

    assert has_element?(plan.view, plan.id, "FV/8/2026")
    assert has_element?(plan.view, "#{plan.id} ins", "client@example.com")
    assert has_element?(plan.view, "#{plan.id} ins", "05.01.2026 11:00 · first@example.com")
    assert has_element?(plan.view, "#{plan.id} [data-warning]")
    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")

    other =
      open_plan(conn, owner, "send_sales_invoice_email", %{
        input: %{invoice_id: invoice.id, recipient_email: "other@example.com"}
      })

    assert has_element?(other.view, "#{other.id} [data-refusal]")
    refute has_element?(other.view, "#{other.id} button[phx-click='approve']:not([disabled])")

    # Sent on request a moment ago: the card refuses before the user approves.
    Ash.Seed.seed!(SalesInvoiceEmailRequest, %{
      organization_id: invoice.organization_id,
      sales_invoice_id: invoice.id
    })

    limited =
      open_plan(conn, owner, "send_sales_invoice_email", %{
        input: %{invoice_id: invoice.id, recipient_email: "client@example.com"}
      })

    assert has_element?(limited.view, "#{limited.id} [data-refusal]", "24")
    refute has_element?(limited.view, "#{limited.id} button[phx-click='approve']:not([disabled])")
  end

  test "the card of a payment reminder shows the amount left and what was already paid", %{
    conn: conn
  } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    invoice =
      seed_draft(scope, %{
        invoice_number: "FV/9/2026",
        ksef_number: "KSEF-9",
        ksef_invoice_kind: :vat,
        payment_method: :transfer,
        buyer_email: "client@example.com",
        due_date: Date.add(LocalDate.today(), -1)
      })

    account = bank_account_fixture!(owner)

    transfer =
      Ash.Seed.seed!(Transaction, %{
        organization_id: scope.tenant,
        bank_account_id: account.id,
        amount: Money.new!(:PLN, "100.00"),
        booking_date: LocalDate.today(),
        value_date: LocalDate.today(),
        debtor_name: "Acme Sp. z o.o.",
        remittance_information_unstructured: "Zapłata"
      })

    Invoicing.connect_sales_invoice_transactions!(invoice, [transfer.id], scope: scope)

    plan =
      open_plan(conn, owner, "send_sales_invoice_payment_reminder", %{
        input: %{invoice_id: invoice.id, recipient_email: "client@example.com"}
      })

    assert has_element?(plan.view, plan.id, "FV/9/2026")
    assert has_element?(plan.view, "#{plan.id} ins", "client@example.com")
    assert has_element?(plan.view, "#{plan.id} ins", "23,00\u00A0zł")
    assert has_element?(plan.view, "#{plan.id} ins", "100,00\u00A0zł")
    assert has_element?(plan.view, "#{plan.id} [data-warning]")
    assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
  end

  test "the card of a payment shows how much of the transfer pays the invoice and what is left",
       %{
         conn: conn
       } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    invoice = seed_draft(scope, %{invoice_number: "FV/9/2026", ksef_number: "KSEF-9"})

    transfer =
      Ash.Seed.seed!(Transaction, %{
        organization_id: scope.tenant,
        bank_account_id: bank_account_fixture!(owner).id,
        amount: Money.new!(:PLN, "500.00"),
        booking_date: LocalDate.today(),
        value_date: LocalDate.today(),
        debtor_name: "Acme Sp. z o.o."
      })

    connect = fn amount ->
      open_plan(conn, owner, "connect_sales_invoice_transactions", %{
        id: invoice.id,
        input: %{transaction_ids: [transfer.id], amount: %{amount: amount, currency: "PLN"}}
      })
    end

    part = connect.("100.00")
    assert has_element?(part.view, "#{part.id} ins", "100,00\u00A0zł")
    assert has_element?(part.view, "#{part.id} ins", "23,00\u00A0zł")
    assert has_element?(part.view, "#{part.id} button[phx-click='approve']:not([disabled])")

    # The invoice is for 123.00.
    too_much = connect.("200.00")
    assert has_element?(too_much.view, "#{too_much.id} [data-refusal]")

    refute has_element?(
             too_much.view,
             "#{too_much.id} button[phx-click='approve']:not([disabled])"
           )
  end

  test "invoices e-mailed from one card count towards each other's limits, and the assistant learns why",
       %{
         conn: conn
       } do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    # The company is new, so it sends three invoices in 24 hours.
    calls =
      for number <- 1..4 do
        invoice =
          seed_draft(scope, %{
            invoice_number: "FV/#{number}/2026",
            ksef_number: "KSEF-#{number}",
            buyer_email: "client@example.com"
          })

        {"send_sales_invoice_email", %{input: %{invoice_id: invoice.id, recipient_email: "client@example.com"}}}
      end

    allowed = open_plan(conn, owner, Enum.take(calls, 3))
    assert has_element?(allowed.view, "#{allowed.id} button[phx-click='approve']:not([disabled])")

    refused = open_plan(conn, owner, calls)
    refute has_element?(refused.view, "#{refused.id} button[phx-click='approve']:not([disabled])")

    # Left in the queue, the turn does not clear the decisions; the view queues it in its own process.
    Oban.Testing.with_testing_mode(:manual, fn ->
      :sys.replace_state(refused.view.pid, fn state ->
        Process.put(:oban_testing, :manual)
        state
      end)

      refused.view |> element("#{refused.id} button[phx-click='deny']") |> render_click()
    end)

    assert %{
             "call-1" => "deny",
             "call-2" => "deny",
             "call-3" => "deny",
             "call-4" => %{"refusal" => reason}
           } =
             approvals =
             Assistant.get_conversation!(refused.conversation_id, scope: scope).approvals

    assert %{"call-1" => {:deny, offer_again}, "call-4" => {:deny, explanation}} =
             ToolPolicy.approvals(approvals)

    assert explanation =~ reason
    assert offer_again =~ "was not refused"
  end

  describe "the card of an invoice's payment" do
    setup do
      owner = admin_fixture(%{plan: :przedsiebiorca})

      %{
        owner: owner,
        scope: Scope.new!(owner, owner.member.organization_id),
        account: bank_account_fixture!(owner)
      }
    end

    test "warns when a transfer is above a cost, and says what a smaller one leaves to pay",
         %{conn: conn} = context do
      cost = seed_cost(context, "-100.00")
      part = seed_payment(context, "-60.00")

      for {transfer, warned?} <- [
            {seed_payment(context, "-100.00"), false},
            {seed_payment(context, "-150.00"), true},
            {part, false}
          ] do
        plan = open_plan(conn, context.owner, [connect_cost(cost, transfer)])
        assert has_element?(plan.view, "#{plan.id} [data-warning]") == warned?
        assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
      end

      smaller = open_plan(conn, context.owner, [connect_cost(cost, part)])
      assert has_element?(smaller.view, smaller.id, translated("Amount left to pay"))
      assert has_element?(smaller.view, smaller.id, "40,00")

      # The rest of the installments pays it whole.
      Invoicing.connect_cost_invoice_transactions!(cost, [part.id], scope: context.scope)

      rest =
        open_plan(conn, context.owner, [connect_cost(cost, seed_payment(context, "-40.00"))])

      refute has_element?(rest.view, "#{rest.id} [data-warning]")

      # A prepayment pays none of the rest, but the transfers are above the cost together.
      prepaid =
        Ash.Seed.update!(seed_cost(context, "-100.00"), %{paid_before_issue: Decimal.new("40.00")})

      earlier = seed_payment(context, "-40.00")
      Ash.Seed.update!(earlier, %{booking_date: Date.add(prepaid.issue_date, -3)})
      Invoicing.connect_cost_invoice_transactions!(prepaid, [earlier.id], scope: context.scope)

      twice =
        open_plan(conn, context.owner, [connect_cost(prepaid, seed_payment(context, "-70.00"))])

      assert has_element?(twice.view, "#{twice.id} [data-warning]")

      # An earlier transfer paid 50.00 of this cost, and another cost with the rest until that was unlinked.
      shared = seed_payment(context, "-150.00")
      [first, second] = costs = for _ <- 1..2, do: seed_cost(context, "-100.00")

      for paid <- costs,
          do: Invoicing.connect_cost_invoice_transactions!(paid, [shared.id], scope: context.scope)

      above =
        open_plan(conn, context.owner, [connect_cost(second, seed_payment(context, "-60.00"))])

      assert has_element?(above.view, "#{above.id} [data-warning]")

      Invoicing.disconnect_cost_invoice_transactions!(first, [shared.id], scope: context.scope)

      next =
        open_plan(conn, context.owner, [connect_cost(second, seed_payment(context, "-20.00"))])

      refute has_element?(next.view, "#{next.id} [data-warning]")
      assert has_element?(next.view, next.id, "30,00")
    end

    test "takes one transfer for two costs as it is", %{conn: conn} = context do
      transfer = seed_payment(context, "-300.00")

      plan =
        open_plan(conn, context.owner, [
          connect_cost(seed_cost(context, "-100.00"), transfer),
          connect_cost(seed_cost(context, "-200.00"), transfer)
        ])

      refute has_element?(plan.view, "#{plan.id} [data-warning]")
      assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
    end

    test "warns about another currency alone, and about money that goes the wrong way",
         %{conn: conn} = context do
      cost = seed_cost(context, "-100.00")

      foreign =
        open_plan(conn, context.owner, [
          connect_cost(cost, seed_payment(context, Money.new!(:EUR, "-25.00")))
        ])

      assert has_element?(foreign.view, "#{foreign.id} [data-warning]", "EUR")
      refute has_element?(foreign.view, "#{foreign.id} [data-warning]", "100,00")

      sale = seed_draft(context.scope, %{invoice_number: "FV 12/2026"})

      # The invoice is for 123.00 and may be paid in parts.
      for {amount, warned?} <- [{"50.00", false}, {"-123.00", true}] do
        plan =
          open_plan(conn, context.owner, [connect_sale(sale, seed_payment(context, amount))])

        assert has_element?(plan.view, "#{plan.id} [data-warning]") == warned?
      end

      # An installment in another currency says nothing of the next one.
      euro = seed_payment(context, Money.new!(:EUR, "25.00"))
      Invoicing.connect_sales_invoice_transactions!(sale, [euro.id], scope: context.scope)

      next =
        open_plan(conn, context.owner, [connect_sale(sale, seed_payment(context, "50.00"))])

      refute has_element?(next.view, "#{next.id} [data-warning]")
    end

    test "asks whether a transfer belongs to a cancelled sale nobody linked a payment to",
         %{conn: conn} = context do
      sale = seed_draft(context.scope, %{invoice_number: "FV 13/2026", ksef_number: "KSEF-13"})
      cancel(sale, context.scope)

      warning =
        translated("The invoice was cancelled with a correction. Approve only if this is its payment or its refund.")

      for amount <- ["123.00", "-123.00"] do
        plan =
          open_plan(conn, context.owner, [connect_sale(sale, seed_payment(context, amount))])

        assert has_element?(plan.view, "#{plan.id} [data-warning]", warning)
        assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
      end

      # With its payment linked, the refund is what is left to link.
      payment = seed_payment(context, "123.00")
      Invoicing.connect_sales_invoice_transactions!(sale, [payment.id], scope: context.scope)

      refund =
        open_plan(conn, context.owner, [connect_sale(sale, seed_payment(context, "-123.00"))])

      refute has_element?(refund.view, "#{refund.id} [data-warning]")
    end

    test "takes a transfer as earlier calls of the card leave it", %{conn: conn} = context do
      salary = seed_salary(context, "-100.00")
      cost = seed_cost(context, "-100.00")
      sale = seed_draft(context.scope, %{invoice_number: "FV 14/2026"})
      wrong_sale = seed_draft(context.scope, %{invoice_number: "FV 15/2026"})

      expected =
        Ash.Seed.seed!(ExpectedTransaction, %{
          organization_id: context.scope.tenant,
          date: ~D[2026-01-10],
          amount: Money.new!(:PLN, "123.00"),
          description: "Acme"
        })

      fulfilling = seed_payment(context, "123.00")
      misplaced = seed_payment(context, "123.00")

      Finances.connect_expected_transaction_transactions!(expected, [fulfilling.id], scope: context.scope)

      Invoicing.connect_sales_invoice_transactions!(wrong_sale, [misplaced.id], scope: context.scope)

      for [release, connect] <- [
            [{"disconnect_transaction_salary", %{id: salary.id}}, connect_cost(cost, salary)],
            [
              payment_call("disconnect_expected_transaction_transactions", expected, fulfilling),
              connect_sale(sale, fulfilling)
            ],
            [
              payment_call("disconnect_sales_invoice_transactions", wrong_sale, misplaced),
              connect_sale(sale, misplaced)
            ]
          ] do
        plan = open_plan(conn, context.owner, [release, connect])
        refute has_element?(plan.view, "#{plan.id} [data-refusal]")
        refute has_element?(plan.view, "#{plan.id} [data-warning]")
        assert has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")

        # Approved in this order, the link would come first and fail.
        reversed = open_plan(conn, context.owner, [connect, release])
        assert has_element?(reversed.view, "#{reversed.id} [data-refusal]")
      end
    end

    test "offers a plan exactly when every step of it goes through", context do
      link = &Invoicing.connect_sales_invoice_transactions!(&1, [&2.id], scope: context.scope)

      # As the wizard links the transfer that paid the pro forma, past the expected payment.
      link_paid =
        &Invoicing.connect_transaction_to_invoices(&2.id, [{:sales, &1.id}], context.scope)

      fulfil =
        &Finances.connect_expected_transaction_transactions!(&1, [&2.id], scope: context.scope)

      connect_expected = &payment_call("connect_expected_transaction_transactions", &1, &2)
      disconnect_expected = &payment_call("disconnect_expected_transaction_transactions", &1, &2)
      disconnect_sale = &payment_call("disconnect_sales_invoice_transactions", &1, &2)
      delete_expected = &{"delete_expected_transaction", %{id: &1.id}}

      connect_salary =
        &{"connect_transaction_salary", %{id: &1.id, input: %{salary_member_id: &2.id, salary_month: &3}}}

      connect_trip =
        &{"connect_transaction_delegation", %{id: &1.id, input: %{delegation_id: &2.id, delegation_payment: "advance"}}}

      twice = fn {name, arguments} ->
        {name, update_in(arguments, [:input, :transaction_ids], &(&1 ++ &1))}
      end

      plans = [
        {"the payment moves from the expected payment to the invoice", false,
         fn ->
           {sale, expected} = seed_paid_sale(context)
           payment = seed_payment(context, "123.00")
           fulfil.(expected, payment)
           [disconnect_expected.(expected, payment), connect_sale(sale, payment)]
         end},
        {"the right payment takes the place of a wrong one", false,
         fn ->
           {sale, _expected} = seed_paid_sale(context)
           wrong = seed_payment(context, "123.00")
           link_paid.(sale, wrong)
           [disconnect_sale.(sale, wrong), connect_sale(sale, seed_payment(context, "123.00"))]
         end},
        {"the right payment takes its place at the expected payment", true,
         fn ->
           {sale, expected} = seed_paid_sale(context)
           wrong = seed_payment(context, "123.00")
           link_paid.(sale, wrong)

           [
             disconnect_sale.(sale, wrong),
             connect_expected.(expected, seed_payment(context, "123.00"))
           ]
         end},
        {"a link with a correction is made again", false,
         fn ->
           {sale, _expected} = seed_paid_sale(context)
           correction = correct(sale, 200, context.scope)
           payment = seed_payment(context, "123.00")
           link_paid.(correction, payment)
           [disconnect_sale.(correction, payment), connect_sale(correction, payment)]
         end},
        {"the expected payment comes, and then what a correction added", true,
         fn ->
           {sale, expected} = seed_paid_sale(context)
           correct(sale, 200, context.scope)

           [
             connect_expected.(expected, seed_payment(context, "123.00")),
             connect_sale(sale, seed_payment(context, "123.00"))
           ]
         end},
        {"what a correction added comes, and then the expected payment", false,
         fn ->
           {sale, _expected} = seed_paid_sale(context)
           correct(sale, 200, context.scope)

           for amount <- ["50.00", "123.00"],
               do: connect_sale(sale, seed_payment(context, amount))
         end},
        {"one transfer pays two invoices", true,
         fn ->
           payment = seed_payment(context, "200.00")
           for _sale <- 1..2, do: connect_sale(seed_numbered(context), payment)
         end},
        {"one transfer has nothing left for the second invoice", false,
         fn ->
           payment = seed_payment(context, "123.00")
           for _sale <- 1..2, do: connect_sale(seed_numbered(context), payment)
         end},
        {"a transfer linked to the sale is linked to it again", true,
         fn ->
           sale = seed_numbered(context)
           payment = seed_payment(context, "123.00")
           link.(sale, payment)
           for _time <- 1..2, do: connect_sale(sale, payment)
         end},
        {"a transfer linked to the cost is linked to it again, named twice", true,
         fn ->
           cost = seed_cost(context, "-100.00")
           payment = seed_payment(context, "-100.00")
           Invoicing.connect_cost_invoice_transactions!(cost, [payment.id], scope: context.scope)
           [connect_cost(cost, payment), twice.(connect_cost(cost, payment))]
         end},
        {"a new transfer is named twice for a cost", true,
         fn ->
           [twice.(connect_cost(seed_cost(context, "-100.00"), seed_payment(context, "-100.00")))]
         end},
        {"a transfer replaces another that paid the whole invoice", true,
         fn ->
           sale = seed_numbered(context)
           wrong = seed_payment(context, "123.00")
           link.(sale, wrong)

           {name, arguments} = connect_sale(sale, seed_payment(context, "123.00"))
           amount = %{amount: "100.00", currency: "PLN"}
           [disconnect_sale.(sale, wrong), {name, put_in(arguments, [:input, :amount], amount)}]
         end},
        {"a transfer linked to an invoice is to fulfil an expected payment", false,
         fn ->
           {_sale, expected} = seed_paid_sale(context)
           payment = seed_payment(context, "123.00")
           [connect_sale(seed_numbered(context), payment), connect_expected.(expected, payment)]
         end},
        {"a transfer linked to a cost is to be skipped", false,
         fn ->
           payment = seed_payment(context, "-100.00")

           [
             connect_cost(seed_cost(context, "-100.00"), payment),
             {"skip_transaction_for_matching", %{id: payment.id}}
           ]
         end},
        {"a transfer is unlinked twice", false,
         fn ->
           sale = seed_numbered(context)
           payment = seed_payment(context, "123.00")
           link.(sale, payment)
           for _time <- 1..2, do: disconnect_sale.(sale, payment)
         end},
        {"a transfer is linked to a draft the plan deletes", false,
         fn ->
           draft = seed_draft(context.scope)

           [
             {"delete_sales_invoice_draft", %{id: draft.id}},
             connect_sale(draft, seed_payment(context, "123.00"))
           ]
         end},
        {"a transfer unlinked from a sale twice in one call", true,
         fn ->
           sale = seed_numbered(context)
           payment = seed_payment(context, "123.00")
           link.(sale, payment)

           [
             connect_cost(seed_cost(context, "-100.00"), seed_payment(context, "-100.00")),
             twice.(disconnect_sale.(sale, payment))
           ]
         end},
        {"a transfer named twice for an expected payment, and taken off so again", true,
         fn ->
           {_sale, expected} = seed_paid_sale(context)
           payment = seed_payment(context, "123.00")

           [
             connect_cost(seed_cost(context, "-100.00"), seed_payment(context, "-100.00")),
             twice.(connect_expected.(expected, payment)),
             twice.(disconnect_expected.(expected, payment))
           ]
         end},
        {"five transfers pay five salaries", true,
         fn ->
           for amount <- 501..505 do
             connect_salary.(
               seed_payment(context, "-#{amount}.00"),
               seed_employee(context),
               "2025-12-01"
             )
           end
         end},
        {"a skipped transfer is to pay a salary", false,
         fn ->
           payment = seed_payment(context, "-500.00")

           [
             {"skip_transaction_for_matching", %{id: payment.id}},
             connect_salary.(payment, seed_employee(context), "2025-12-01")
           ]
         end},
        {"a transfer taken off a sale is to pay a salary out of its range", false,
         fn ->
           sale = seed_numbered(context)
           payment = seed_payment(context, "-100.00")
           link.(sale, payment)

           [
             disconnect_sale.(sale, payment),
             connect_salary.(payment, seed_employee(context), "2024-01-01")
           ]
         end},
        {"two transfers are to pay one salary", false,
         fn ->
           employee = seed_employee(context)

           for _time <- 1..2,
               do: connect_salary.(seed_payment(context, "-500.00"), employee, "2025-12-01")
         end},
        {"two transfers are to pay one advance of a business trip", false,
         fn ->
           trip = seed_trip(context.owner)
           for _time <- 1..2, do: connect_trip.(seed_payment(context, "-500.00"), trip)
         end},
        {"two transfers pay the advances of two business trips", true,
         fn ->
           for _time <- 1..2,
               do: connect_trip.(seed_payment(context, "-500.00"), seed_trip(context.owner))
         end},
        {"an expected payment is fulfilled and then deleted", false,
         fn ->
           expected = seed_expected(context)

           [
             connect_expected.(expected, seed_payment(context, "123.00")),
             delete_expected.(expected)
           ]
         end},
        {"a deleted expected payment is to be fulfilled", false,
         fn ->
           expected = seed_expected(context)

           [
             delete_expected.(expected),
             connect_expected.(expected, seed_payment(context, "123.00"))
           ]
         end},
        {"an expected payment grows to what a transfer brings to its sale", false,
         fn ->
           {sale, expected} = seed_paid_sale(context)
           amount = %{amount: "246.00", currency: "PLN"}

           [
             {"update_expected_transaction", %{id: expected.id, input: %{amount: amount}}},
             connect_sale(sale, seed_payment(context, "246.00"))
           ]
         end},
        {"a pair is refused after the transfer fulfilled the sale's expected payment", false,
         fn ->
           {sale, expected} = seed_paid_sale(context)
           payment = seed_payment(context, "123.00")

           [
             connect_expected.(expected, payment),
             {"refuse_payment_match", %{input: %{invoice_id: sale.id, transaction_id: payment.id}}}
           ]
         end},
        {"a note is added to a sale whose payment is linked", true,
         fn ->
           sale = seed_numbered(context)

           [
             connect_sale(sale, seed_payment(context, "123.00")),
             {"update_sales_invoice_internal_note", %{id: sale.id, input: %{internal_note: "Paid"}}}
           ]
         end}
      ]

      results =
        for {title, _offered?, calls} <- plans do
          calls = calls.()
          {conversation, scope} = seed_plan(context.owner, calls)

          # As the assistant's view reads it; opening the page for each plan takes seconds.
          messages =
            Assistant.list_messages!(%{conversation_id: conversation.id},
              scope: scope,
              page: false
            )

          plan = Presentation.plan(%{conversation | messages: messages}, scope)
          offered? = plan.available?
          explained? = Enum.any?(plan.calls, & &1.refusal)
          {title, offered?, explained?, Enum.map(calls, &carried_out?(&1, context.scope))}
        end

      for {{title, offered?, _calls}, {title, shown?, explained?, steps}} <-
            Enum.zip(plans, results) do
        assert {title, shown?, explained?, Enum.all?(steps)} ==
                 {title, offered?, not offered?, offered?},
               inspect(results, pretty: true)
      end
    end

    test "can be rejected when the invoice is a draft without a currency",
         %{conn: conn} = context do
      draft = seed_draft(context.scope, %{currency: nil})
      skip = {"skip_sales_invoice", %{id: draft.id}}

      for _linked_before? <- [false, true] do
        payment = seed_payment(context, "123.00")

        # The list of invoices does not open with such a draft on it.
        plan =
          open_plan(
            conn,
            context.owner,
            [connect_sale(draft, payment), skip],
            ~p"/zarzadzanie/pracownicy"
          )

        assert has_element?(plan.view, "#{plan.id} button[phx-click='deny']")
        refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")

        Invoicing.connect_sales_invoice_transactions!(draft, [payment.id], scope: context.scope)
      end
    end

    test "leaves out a transfer the same card unlinks", %{conn: conn} = context do
      for {wrong, amount} <- [
            {"-100.00", "-100.00"},
            {Money.new!(:EUR, "-25.00"), "-100.00"}
          ] do
        cost = seed_cost(context, "-100.00")
        wrong = seed_payment(context, wrong)
        Invoicing.connect_cost_invoice_transactions!(cost, [wrong.id], scope: context.scope)

        plan =
          open_plan(conn, context.owner, [
            payment_call("disconnect_cost_invoice_transactions", cost, wrong),
            connect_cost(cost, seed_payment(context, amount))
          ])

        refute has_element?(plan.view, "#{plan.id} [data-warning]")
      end
    end

    test "refuses what the write refuses, with the same reason", %{conn: conn} = context do
      correction =
        context.scope
        |> seed_draft(%{invoice_number: "FV 13/2026", ksef_number: "KSEF-13"})
        |> cancel(context.scope)

      salary = seed_salary(context, "-100.00")
      cost = seed_cost(context, "-100.00")
      transfer = seed_payment(context, "123.00")

      for {{_name, %{input: %{transaction_ids: ids}}} = call, connect} <- [
            {connect_sale(correction, transfer),
             &Invoicing.connect_sales_invoice_transactions(correction, &1, scope: context.scope)},
            {connect_cost(cost, salary), &Invoicing.connect_cost_invoice_transactions(cost, &1, scope: context.scope)}
          ] do
        assert {:error, %Ash.Error.Invalid{errors: [%{message: reason}]}} = connect.(ids)
        plan = open_plan(conn, context.owner, [call])

        assert has_element?(
                 plan.view,
                 "#{plan.id} [data-refusal]",
                 Gettext.gettext(Firmowid.Gettext, reason)
               )

        refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']:not([disabled])")
      end
    end
  end

  defp connect_cost(invoice, transfer), do: payment_call("connect_cost_invoice_transactions", invoice, transfer)

  defp connect_sale(invoice, transfer), do: payment_call("connect_sales_invoice_transactions", invoice, transfer)

  defp payment_call(name, invoice, transfer), do: {name, %{id: invoice.id, input: %{transaction_ids: [transfer.id]}}}

  defp seed_cost(%{scope: scope}, amount) do
    Ash.Seed.seed!(CostInvoice, %{
      organization_id: scope.tenant,
      invoice_identifier: "FV #{System.unique_integer([:positive])}/2026",
      issue_date: ~D[2026-01-05],
      due_date: ~D[2026-01-15],
      seller_display_name: "Acme Sp. z o.o.",
      amount: Money.new!(:PLN, amount)
    })
  end

  # Runs the tool as the assistant does once its card is approved.
  defp carried_out?({name, arguments}, scope) do
    tool = Enum.find(ToolPolicy.tools(scope), &(to_string(&1.name) == name))
    arguments = arguments |> Jason.encode!() |> Jason.decode!()

    match?(
      {:ok, _result, _raw},
      AshAi.Tools.execute(tool, arguments, %{actor: scope.actor, tenant: scope.tenant})
    )
  end

  defp seed_numbered(context, attributes \\ %{}) do
    number = System.unique_integer([:positive])

    seed_draft(
      context.scope,
      Map.merge(%{invoice_number: "FV #{number}/2026", ksef_number: "KSEF-#{number}"}, attributes)
    )
  end

  # A sale for 123.00 paid when issued, and the payment it expects.
  defp seed_paid_sale(%{scope: scope} = context) do
    sale = seed_numbered(context, %{paid_on: LocalDate.today()})

    expected =
      Ash.Seed.seed!(ExpectedTransaction, %{
        organization_id: scope.tenant,
        date: LocalDate.today(),
        amount: Money.new!(:PLN, "123.00"),
        description: sale.invoice_number
      })

    Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
      organization_id: scope.tenant,
      sales_invoice_id: sale.id,
      expected_transaction_id: expected.id
    })

    {sale, expected}
  end

  # An expectation a person recorded, which a person may delete.
  defp seed_expected(%{scope: scope}) do
    Ash.Seed.seed!(ExpectedTransaction, %{
      organization_id: scope.tenant,
      date: LocalDate.today(),
      amount: Money.new!(:PLN, "123.00"),
      description: "Acme"
    })
  end

  defp correct(invoice, net, scope) do
    number = System.unique_integer([:positive])

    seed_sales_invoice!(
      %{
        invoice_number: "KOR #{number}/2026",
        ksef_number: "KSEF-KOR-#{number}",
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        issue_date: LocalDate.today(),
        currency: "PLN",
        sales_invoice_items: [
          %{
            name: "Consulting",
            quantity: Decimal.new(1),
            unit: "szt",
            unit_price: Decimal.new(net),
            vat_rate: "23"
          }
        ]
      },
      scope: scope
    )
  end

  # A correction without items brings the total to zero, which cancels the invoice.
  defp cancel(invoice, scope) do
    seed_sales_invoice!(
      %{
        invoice_number: "KOR 1/2026",
        ksef_number: "KSEF-KOR-1",
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        issue_date: LocalDate.today(),
        currency: "PLN"
      },
      scope: scope
    )
  end

  defp seed_employee(%{scope: scope}) do
    %{member: member} = user_in_org_fixture(scope.tenant)

    Ash.Seed.seed!(UserSalary, %{
      member_id: member.id,
      organization_id: scope.tenant,
      hourly_rate: Decimal.new(100),
      starts_at: ~U[2025-01-01 00:00:00Z]
    })

    project = Ash.Seed.seed!(Project, %{name: "Acme #{member.id}", organization_id: scope.tenant})

    # Ten hours of December.
    Ash.Seed.seed!(Session, %{
      member_id: member.id,
      organization_id: scope.tenant,
      project_id: project.id,
      title: "Consulting",
      start_datetime: ~U[2025-12-01 08:00:00Z],
      end_datetime: ~U[2025-12-01 18:00:00Z]
    })

    member
  end

  defp seed_salary(context, amount) do
    context
    |> seed_payment(amount)
    |> Ash.Seed.update!(%{
      salary_month: ~D[2026-01-01],
      salary_member_id: context.owner.member.id
    })
  end

  defp seed_payment(context, amount) when is_binary(amount), do: seed_payment(context, Money.new!(:PLN, amount))

  defp seed_payment(%{scope: scope, account: account}, amount) do
    Ash.Seed.seed!(Transaction, %{
      organization_id: scope.tenant,
      bank_account_id: account.id,
      creditor_name: "Acme Sp. z o.o.",
      amount: amount,
      booking_date: ~D[2026-01-10],
      value_date: ~D[2026-01-10]
    })
  end

  # Opens the assistant on a conversation that waits for approval of one tool call, or of several.
  defp open_plan(conn, owner, name, arguments) when is_binary(name), do: open_plan(conn, owner, [{name, arguments}])

  defp open_plan(conn, owner, calls, path), do: open_plan_on(path, conn, owner, calls)

  defp open_plan(conn, owner, calls), do: open_plan_on(~p"/fakturowanie?filtr=faktury", conn, owner, calls)

  defp open_plan_on(path, conn, owner, calls) do
    {conversation, _scope} = seed_plan(owner, calls)

    %{
      view: open_assistant(conn, owner, path),
      id: "#assistant-plan-#{conversation.version}",
      conversation_id: conversation.id
    }
  end

  defp seed_plan(owner, calls) do
    scope = Scope.new!(owner, owner.member.organization_id)

    calls =
      for {{name, arguments}, number} <- Enum.with_index(calls, 1) do
        %{
          "type" => "tool_call",
          "id" => "call-#{number}",
          "name" => name,
          "arguments" => Jason.encode!(arguments)
        }
      end

    conversation =
      seed_conversation(scope, owner, :awaiting_approval, [
        {:user, [%{"type" => "text", "text" => "Zmień dane."}]},
        {:assistant, calls}
      ])

    {conversation, scope}
  end

  defp assert_changes_nothing(plan, reason) do
    assert has_element?(plan.view, "#{plan.id} [data-refusal]", translated(reason))
    refute has_element?(plan.view, "#{plan.id} button[phx-click='approve']")
  end

  defp translated(message), do: Gettext.gettext(Firmowid.Gettext, message)

  defp open_trip_plan(conn, owner, transfer, trip_id) do
    open_plan(conn, owner, "connect_transaction_delegation", %{
      id: transfer.id,
      input: %{delegation_id: trip_id, delegation_payment: "advance"}
    })
  end

  defp trip_owner do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    Ash.Seed.update!(owner.member, %{name: "Anna Nowak"})
    owner
  end

  defp seed_transfer(owner, amount) do
    Ash.Seed.seed!(Transaction, %{
      organization_id: owner.member.organization_id,
      bank_account_id: bank_account_fixture!(owner).id,
      creditor_name: "Jan Kowalski",
      amount: Money.new!(:PLN, amount),
      booking_date: ~D[2026-01-10],
      value_date: ~D[2026-01-10]
    })
  end

  # Approved, so its advance may be paid.
  defp seed_trip(owner, attributes \\ %{}) do
    Ash.Seed.seed!(
      Delegation,
      Map.merge(
        %{
          organization_id: owner.member.organization_id,
          member_id: owner.member.id,
          status: :in_progress,
          advance_amount: Money.new!(:PLN, 500),
          title: "Wyjazd do klienta",
          billing_month: ~D[2026-01-01],
          command_date: ~D[2026-01-05],
          destination: "Kraków",
          transport_types: [:railway],
          purpose: "Spotkanie z klientem",
          expected_cost: Money.new!(:PLN, 500),
          start_date: ~D[2026-01-12],
          end_date: ~D[2026-01-13],
          reference: "TRIP-#{System.unique_integer([:positive])}"
        },
        attributes
      )
    )
  end

  # Opens the assistant on the person's latest conversation.
  defp open_assistant(conn, user, path \\ ~p"/fakturowanie?filtr=faktury") do
    {:ok, page, _html} = conn |> log_in_user(user) |> live(path)
    view = find_live_child(page, "floating-assistant-#{user.member.organization_id}")
    view |> element("#assistant-launcher") |> render_click()
    view
  end

  defp seed_document_invoice(scope) do
    path = Briefly.create!(extname: ".pdf")
    File.write!(path, "%PDF-1.4")
    {:ok, blob} = Blobs.create_blob(path, "application/pdf", "faktura.pdf", scope: scope)

    Ash.Seed.seed!(CostInvoice, %{
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme Sp. z o.o.",
      invoice_identifier: "FK/1",
      description: "Usługa",
      sale_date: ~D[2026-03-10],
      issue_date: ~D[2026-03-10],
      amount: Money.new!(:PLN, -100),
      organization_id: scope.tenant,
      blob_id: blob.id
    })
  end

  # A draft of an organization whose seller data is complete enough to preview it.
  defp seed_draft(scope, attributes \\ %{}) do
    organization =
      scope.tenant
      |> Core.get_organization!(scope: scope)
      |> Ash.Seed.update!(%{address: "ul. Sprzedawcy 3, Gdańsk"})

    SalesInvoice
    |> Ash.Seed.seed!(%{
      organization_id: scope.tenant,
      seller_display_name: organization.name,
      issue_date: LocalDate.today(),
      sale_date: Date.utc_today(),
      due_date: Date.add(Date.utc_today(), 7),
      payment_method: :cash,
      currency: "PLN",
      buyer_type: :company,
      buyer_country: "PL",
      buyer_id: "1111111111",
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_address: "ul. Przykładowa 1, Warszawa",
      sales_invoice_items: [
        %{
          organization_id: scope.tenant,
          index: 0,
          name: "Consulting",
          quantity: Decimal.new(1),
          unit: "szt",
          unit_price: Decimal.new(100),
          vat_rate: "23"
        }
      ]
    })
    |> Ash.Seed.update!(attributes)
  end

  defp seed_conversation(scope, owner, status, messages, version \\ 1) do
    [{:user, [%{"type" => "text", "text" => title} | _]} | _] = messages

    conversation =
      Ash.Seed.seed!(Conversation, %{
        organization_id: scope.tenant,
        user_id: owner.id,
        status: status,
        title: title,
        version: version
      })

    Enum.each(messages, fn {role, parts} ->
      Ash.Seed.seed!(Message, %{
        conversation_id: conversation.id,
        organization_id: scope.tenant,
        role: role,
        parts: parts
      })
    end)

    conversation
  end

  defp worker_opts(scope) do
    [
      actor: %{assistant_worker?: true},
      tenant: scope.tenant,
      context: %{private: %{ash_oban?: true}}
    ]
  end
end
