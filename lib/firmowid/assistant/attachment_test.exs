defmodule Firmowid.Assistant.AttachmentTest do
  @moduledoc """
  A cost invoice file attached in the assistant's conversation becomes a cost invoice only through
  its approved tool, and only for the person who attached it.
  """

  use FirmowidWeb.ConnCase
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers
  import Phoenix.LiveViewTest

  alias Ash.Error.Forbidden
  alias Firmowid.Assistant
  alias Firmowid.Assistant.Attachment
  alias Firmowid.Assistant.Conversation
  alias Firmowid.Assistant.Conversation.Worker.Respond
  alias Firmowid.Assistant.Message
  alias Firmowid.Assistant.Transcript
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Scope

  @moduletag capture_log: true

  @pdf "%PDF-1.4 cost invoice from the conversation"

  test "an attached file is sent with the message, and a wrong or too large one is explained", %{
    conn: conn
  } do
    Oban.Testing.with_testing_mode(:manual, fn ->
      accountant = user_fixture(%{role: :accountant})
      scope = Scope.new!(accountant, accountant.member.organization_id)
      assistant = open_assistant(conn, accountant)

      attach(assistant, "umowa.docx", "application/msword", "text")
      assert has_element?(assistant, "#assistant-form [role='alert']", "umowa.docx")
      refute has_element?(assistant, "#assistant-files")

      attach(assistant, "skan.pdf", "application/pdf", String.duplicate("a", 8_000_001))
      assert has_element?(assistant, "#assistant-form [role='alert']", "8 MB")
      refute has_element?(assistant, "#assistant-files")

      # A file still on its way holds the message back, so it cannot leave without the file.
      choose(assistant, "faktura.pdf", "application/pdf", @pdf)
      render_submit(assistant, "send", %{"message" => "Dodaj", "conversation_id" => "new"})
      assert has_element?(assistant, "#assistant-form [role='alert']")
      assert Assistant.list_conversations!(scope: scope) == []
      assistant |> element("#assistant-files button") |> render_click()

      attach(assistant, "faktura.pdf", "application/pdf", @pdf)
      refute has_element?(assistant, "#assistant-form [role='alert']")
      assert has_element?(assistant, "#assistant-files", "faktura.pdf")

      render_submit(assistant, "send", %{"message" => "", "conversation_id" => "new"})
      refute has_element?(assistant, "#assistant-files")
      assert has_element?(assistant, "#assistant-messages", "faktura.pdf")

      assert [conversation] = Assistant.list_conversations!(scope: scope, load: [:messages])
      assert [%{"type" => "file", "id" => id}] = hd(conversation.messages).parts
      assert %{file_name: "faktura.pdf"} = Assistant.get_attachment!(id, scope: scope)

      assert [_answer] = all_enqueued(worker: Respond)

      # The model gets the file's id and name only.
      context = conversation |> Transcript.messages() |> inspect(structs: false)
      assert context =~ id
      refute context =~ @pdf

      assert Invoicing.list_cost_invoices!(%{}, scope: scope) == []
    end)
  end

  test "only roles that add cost invoices can attach a file", %{conn: conn} do
    issuer = user_fixture(%{role: :sales_invoicing})
    scope = Scope.new!(issuer, issuer.member.organization_id)

    refute conn |> open_assistant(issuer) |> has_element?("#assistant-form input[type='file']")

    assert {:error, %Forbidden{}} =
             Assistant.start_conversation(%{text: "Dodaj", attachments: [file()]}, scope: scope)
  end

  test "the approval card names the file, and adding it makes a cost invoice linked to the named transfer",
       %{conn: conn} do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)
    transaction = transfer!(owner)
    {conversation, id} = seed_attachment(scope, owner)

    Ash.Seed.seed!(Message, %{
      conversation_id: conversation.id,
      organization_id: scope.tenant,
      role: :assistant,
      parts: [
        %{"type" => "step"},
        %{
          "type" => "tool_call",
          "id" => "add",
          "name" => "add_cost_invoice_from_attachment",
          "arguments" => Jason.encode!(%{input: %{attachment_id: id, transaction_id: transaction.id}})
        }
      ]
    })

    assistant = open_assistant(conn, owner)
    plan = "#assistant-plan-#{conversation.version}"
    assert has_element?(assistant, plan, "faktura.pdf")
    assert has_element?(assistant, plan, "Supplier Sp. z o.o.")
    assert has_element?(assistant, "#{plan} button[phx-click='approve']:not([disabled])")

    # Added again after a failed reading, the file still goes to the transfer named this time.
    stub_openai_document_extraction({:ok, %{"document_type" => "invalid"}})

    assert %{status: :reading, file_id: failed_id} =
             Assistant.add_cost_invoice_from_attachment!(id, scope: scope)

    assert [%{status: :failed}] =
             Invoicing.wait_for_cost_invoice_files!([failed_id], scope: scope)

    stub_openai_cost_invoice_extraction()

    # Oban reads the file at once in tests.
    assert %{status: :reading, file_id: file_id} =
             Assistant.add_cost_invoice_from_attachment!(id, %{transaction_id: transaction.id}, scope: scope)

    assert [
             %{status: :added, invoice_identifier: "FV/1/2026", cost_invoice_id: invoice_id} =
               added
           ] =
             Invoicing.wait_for_cost_invoice_files!([file_id], scope: scope)

    assert added.transaction_ids == [transaction.id]

    matcher = InvoiceMatching.matcher_scope(scope.tenant)
    assert [%{id: ^invoice_id}] = Invoicing.list_cost_invoices!(%{}, scope: matcher)

    assert %{
             status: :already_added,
             cost_invoice_id: ^invoice_id,
             transaction_ids: [transaction_id]
           } =
             Assistant.add_cost_invoice_from_attachment!(id, scope: scope)

    assert transaction_id == transaction.id
  end

  test "a file attached by someone else cannot be read or added" do
    owner = admin_fixture()
    scope = Scope.new!(owner, owner.member.organization_id)
    {_conversation, id} = seed_attachment(scope, owner)

    colleague = user_fixture(%{role: :admin, organization_id: scope.tenant})
    stranger = admin_fixture()

    for user <- [colleague, stranger] do
      user_scope = Scope.new!(user, user.member.organization_id)
      assert {:error, _not_found} = Assistant.get_attachment(id, scope: user_scope)

      assert {:error, _not_found} =
               Assistant.add_cost_invoice_from_attachment(id, scope: user_scope)
    end

    assert Invoicing.list_cost_invoices!(%{}, scope: scope) == []
  end

  defp open_assistant(conn, user) do
    {:ok, page, _html} = conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury")
    assistant = find_live_child(page, "floating-assistant-#{user.member.organization_id}")

    # Oban's testing mode is kept per process, and the LiveView's own process queues the answer.
    :sys.replace_state(assistant.pid, fn state ->
      Process.put(:oban_testing, :manual)
      state
    end)

    assistant
  end

  # The browser reports the choice first; only an accepted file is then sent.
  defp attach(assistant, name, type, content) do
    input = choose(assistant, name, type, content)
    if has_element?(assistant, "#assistant-files"), do: render_upload(input, name)
  end

  defp choose(assistant, name, type, content) do
    input =
      file_input(assistant, "#assistant-form", :file, [
        %{name: name, type: type, content: content}
      ])

    assistant |> element("#assistant-form input[type='file']") |> render_change(input)
    input
  end

  defp file, do: %{file_name: "faktura.pdf", content_type: "application/pdf", data: @pdf}

  defp seed_attachment(scope, owner) do
    conversation =
      Ash.Seed.seed!(Conversation, %{
        organization_id: scope.tenant,
        user_id: owner.id,
        status: :awaiting_approval,
        title: "faktura.pdf",
        version: 1
      })

    attachment =
      Ash.Seed.seed!(
        Attachment,
        Map.merge(file(), %{conversation_id: conversation.id, organization_id: scope.tenant})
      )

    Ash.Seed.seed!(Message, %{
      conversation_id: conversation.id,
      organization_id: scope.tenant,
      role: :user,
      parts: [%{"type" => "file", "id" => attachment.id, "name" => attachment.file_name}]
    })

    {conversation, attachment.id}
  end

  defp transfer!(admin) do
    Ash.Seed.seed!(Transaction, %{
      creditor_name: "Supplier Sp. z o.o.",
      amount: Money.new!("PLN", Decimal.new("-100.00")),
      booking_date: ~D[2026-01-12],
      value_date: ~D[2026-01-12],
      remittance_information_unstructured: "Payment for invoice",
      bank_account_id: bank_account_fixture!(admin).id,
      organization_id: admin.member.organization_id
    })
  end
end
