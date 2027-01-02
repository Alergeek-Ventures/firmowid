defmodule FirmowidWeb.Onboarding.Views.BankTest do
  @moduledoc "The bank step of the sign-up flow: skipping, and the return from the bank."

  use FirmowidWeb.ConnCase, async: false
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Finances.Workers.OnboardingRequisitionCheckWorker
  alias Firmowid.OnboardingFixtures

  @moduletag capture_log: true

  # The steps follow the account: whoever opens them is logged in already.
  defp visitor_conn, do: log_in_user(build_conn(), Firmowid.AccountsFixtures.user_without_company_fixture())

  @requisition_id "0b6c0f6e-5d0e-4b1f-9a5c-3f1f6a9c1d11"
  @bank "SANDBOXFINANCE_SFIN0000"

  setup do
    # The list of banks is cached for the whole run, and other tests fill it with their own banks.
    Cachex.clear!(:institutions)
    on_exit(fn -> Cachex.clear(:institutions) end)

    Req.Test.stub(:bank_data_institutions, fn conn ->
      Req.Test.json(conn, [
        %{
          "id" => @bank,
          "name" => "Sandbox Finance",
          "transaction_total_days" => "90",
          "logo" => "https://example.com/logo.png",
          "bic" => "SFIN0000",
          "countries" => ["PL"]
        }
      ])
    end)

    Req.Test.stub(:bank_data_requisition, fn conn ->
      case {conn.method, conn.request_path} do
        {"POST", "/api/v2/agreements/enduser/"} ->
          Req.Test.json(conn, %{"id" => "agreement-1"})

        {"POST", "/api/v2/requisitions/"} ->
          Req.Test.json(conn, %{"id" => @requisition_id, "link" => "https://bank.example/login"})

        {"GET", "/api/v2/requisitions/" <> _id} ->
          Req.Test.json(conn, %{"status" => "LN", "accounts" => []})

        {"DELETE", _path} ->
          Req.Test.json(conn, %{})
      end
    end)
  end

  # The visitor starts over with another bank: the requisition under way is forgotten.
  defp choose_another_bank(token) do
    token
    |> Core.get_onboarding_draft!()
    |> Ash.Seed.update!(%{bank_state: :none, bank_requisition_id: nil})
  end

  defp visitor do
    conn = get(visitor_conn(), "/rejestracja/start")
    {recycle(conn), get_session(conn, "onboarding_draft_token")}
  end

  defp draft(token, attrs \\ %{}) do
    OnboardingFixtures.onboarding_draft!(
      Map.merge(
        %{
          token: token,
          nip: "9991792098",
          name: "Acme Sp. z o.o.",
          address: "ul. Przykładowa 1, Warszawa",
          legal_form: :limited_company,
          is_vat_payer: true,
          email: "biuro@example.com",
          industry: :services,
          last_step: :ksef
        },
        attrs
      )
    )
  end

  # The visitor chose the bank and left for it.
  defp sent_to_bank(draft),
    do: Core.start_onboarding_bank!(draft, @bank, 90, "https://firmowid.example/rejestracja/bank/powrot/#{@bank}")

  test "skipping the bank is remembered and goes on to the plan with no stamp" do
    {conn, token} = visitor()
    draft(token)
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    assert has_element?(view, "#bank-search")

    view |> element("#bank-skip") |> render_click()
    assert_patch(view, "/rejestracja/plan")

    assert {:ok, %{bank_state: :skipped, last_step: :bank}} = Core.get_onboarding_draft(token)
    {:ok, _plan, html} = live(conn, "/rejestracja/plan")
    refute html =~ "stamp-press"
  end

  test "coming back from the bank connected puts the stamp and goes on to the plan" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()

    returned = get(conn, "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
    assert redirected_to(returned) == "/rejestracja/bank"

    {:ok, view, _html} = live(recycle(returned), "/rejestracja/bank")
    assert_patch(view, "/rejestracja/plan")
    assert {:ok, %{bank_state: :connected, last_step: :bank}} = Core.get_onboarding_draft(token)
  end

  test "a connected bank entered again stays, and its button goes on" do
    {conn, token} = visitor()
    draft(token, %{bank_state: :connected, last_step: :bank})
    {:ok, view, html} = live(conn, "/rejestracja/bank")
    refute html =~ "stamp-press"

    view |> element("#bank-continue") |> render_click()
    assert_patch(view, "/rejestracja/plan")
  end

  # GoCardless rarely answers on the first question; the stub then speaks with another status.
  defp restub_status(status) do
    Req.Test.stub(:bank_data_requisition, fn conn ->
      case {conn.method, conn.request_path} do
        {"POST", "/api/v2/agreements/enduser/"} ->
          Req.Test.json(conn, %{"id" => "agreement-1"})

        {"POST", "/api/v2/requisitions/"} ->
          Req.Test.json(conn, %{"id" => @requisition_id, "link" => "https://bank.example/login"})

        {"GET", "/api/v2/requisitions/" <> _id} ->
          Req.Test.json(conn, %{"status" => status, "accounts" => []})

        {"DELETE", _path} ->
          Req.Test.json(conn, %{})
      end
    end)
  end

  test "coming back from the bank with an error shows it and marks the bank that failed" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    # GoCardless keeps a consent the visitor cancelled processing for good.
    restub_status("UA")

    returned =
      get(
        conn,
        "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}&error=UserCancelledSession"
      )

    assert redirected_to(returned) =~ "/rejestracja/bank?blad=#{@bank}"

    {:ok, view, _html} = live(recycle(returned), redirected_to(returned))
    assert has_element?(view, "#bank-notice[data-kind=error]")
    assert has_element?(view, "#institution-#{@bank}.border-black")
    assert {:ok, %{bank_state: :failed}} = Core.get_onboarding_draft(token)

    # The bank is optional, and the message itself offers the way on.
    view |> element("#bank-notice-skip") |> render_click()
    assert_patch(view, "/rejestracja/plan")
    assert {:ok, %{bank_state: :skipped}} = Core.get_onboarding_draft(token)
  end

  # The same bank is on the list twice, each entry with a login page of its own.
  test "after an unfinished login the step offers the bank's other entry" do
    personal = "SANTANDER_PL_WBKPPLPP"
    corporate = "SANTANDER_PL_CORP_WBKPPLPP"

    Req.Test.stub(:bank_data_institutions, fn conn ->
      Req.Test.json(
        conn,
        for {id, name} <- [
              {personal, "Erste Bank Polska"},
              {corporate, "Erste Bank Polska Corporate"}
            ] do
          %{"id" => id, "name" => name, "transaction_total_days" => "90", "countries" => ["PL"]}
        end
      )
    end)

    {conn, token} = visitor()
    draft(token)
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    assert has_element?(view, "#institution-#{personal}", "Mini Firma")
    assert has_element?(view, "#institution-#{corporate}", "iBiznes24")
    refute has_element?(view, "#bank-other-entry")

    # The visitor leaves for the bank and comes back by themselves, without its answer.
    view |> element("#institution-#{personal}") |> render_click()
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    view |> element("#bank-again") |> render_click()
    assert has_element?(view, "#bank-other-entry[phx-value-id=#{corporate}]")

    # The second try is cancelled at the bank.
    view |> element("#institution-#{personal}") |> render_click()
    restub_status("UA")

    returned =
      get(
        conn,
        "/rejestracja/bank/powrot/#{personal}?ref=#{@requisition_id}&error=UserCancelledSession"
      )

    {:ok, view, _html} = live(recycle(returned), redirected_to(returned))

    assert {:error, {:redirect, %{to: "https://bank.example/login"}}} =
             view |> element("#bank-notice #bank-other-entry") |> render_click()

    assert {:ok, %{bank_institution_id: ^corporate}} = Core.get_onboarding_draft(token)
  end

  # The error in the address alone must not fail a requisition GoCardless has linked.
  test "an error parameter does not fail a linked requisition" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()

    returned =
      get(
        conn,
        "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}&error=UserCancelledSession"
      )

    assert redirected_to(returned) == "/rejestracja/bank"
    assert {:ok, %{bank_state: :connected}} = Core.get_onboarding_draft(token)
  end

  test "a requisition still processing at the return is checked again until it is linked" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    draft = Core.get_onboarding_draft!(token)
    restub_status("GC")

    returned =
      Oban.Testing.with_testing_mode(:manual, fn ->
        get(conn, "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
      end)

    assert redirected_to(returned) == "/rejestracja/bank"
    assert {:ok, %{bank_state: :connecting}} = Core.get_onboarding_draft(token)

    [job] = all_enqueued(worker: OnboardingRequisitionCheckWorker)

    assert job.args["draft_id"] == draft.id
    assert job.args["requisition_id"] == @requisition_id

    restub_status("LN")
    assert :ok = OnboardingRequisitionCheckWorker.perform(job)
    assert {:ok, %{bank_state: :connected}} = Core.get_onboarding_draft(token)
  end

  # While the consent is still processed the screen offers only the way on; the handler that skips stays
  # for a visitor whose page is older than the screen.
  test "while the bank connects a skip is remembered" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    {:ok, view, _html} = live(conn, "/rejestracja/bank")

    render_click(view, "pomin", %{})
    assert_patch(view, "/rejestracja/plan")
    assert {:ok, %{bank_state: :skipped, last_step: :bank}} = Core.get_onboarding_draft(token)
  end

  test "the elsewhere screen without a known state claims nothing" do
    {conn, _token} = visitor()

    for path <- ["/rejestracja/bank/polaczono", "/rejestracja/bank/polaczono?stan=inne"] do
      assert {:error, {:live_redirect, %{to: "/rejestracja/bank"}}} = live(conn, path)
    end
  end

  test "a return in a browser without the flow's cookie says the bank is saved" do
    {_conn, token} = visitor()
    token |> draft() |> sent_to_bank()

    returned = get(visitor_conn(), "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
    assert redirected_to(returned) == "/rejestracja/bank/polaczono?stan=ok"
    {:ok, view, _html} = live(recycle(returned), "/rejestracja/bank/polaczono?stan=ok")
    assert has_element?(view, "#step-bank-elsewhere")
  end

  # The timer the step sets after a connected return to let the stamp press.
  @go_on {:go_on, :bank}

  defp connected_return(conn, token) do
    token |> draft() |> sent_to_bank()
    returned = get(conn, "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
    assert redirected_to(returned) == "/rejestracja/bank"
    recycle(returned)
  end

  test "a visitor who has not reached the KSeF step is sent to the step they reached" do
    {conn, token} = visitor()
    draft(token, %{last_step: :company})

    assert {:error, {:live_redirect, %{to: "/rejestracja/ksef"}}} =
             live(conn, "/rejestracja/bank")
  end

  test "the search filters the banks and says when none matches, keeping the skip" do
    Req.Test.stub(:bank_data_institutions, fn conn ->
      Req.Test.json(conn, [
        %{
          "id" => @bank,
          "name" => "Sandbox Finance",
          "transaction_total_days" => "90",
          "countries" => ["PL"]
        },
        %{
          "id" => "MBANK_BREXPLPW",
          "name" => "mBank",
          "transaction_total_days" => "90",
          "countries" => ["PL"]
        }
      ])
    end)

    {conn, token} = visitor()
    draft(token)
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    assert has_element?(view, "#institution-#{@bank}")
    assert has_element?(view, "#institution-MBANK_BREXPLPW")

    view |> form("#bank-search", %{query: "mban"}) |> render_change()
    assert has_element?(view, "#institution-MBANK_BREXPLPW")
    refute has_element?(view, "#institution-#{@bank}")

    view |> form("#bank-search", %{query: "Nieistniejący Bank"}) |> render_change()
    refute has_element?(view, "#bank-results button")
    assert has_element?(view, "#bank-results", "Nieistniejący Bank")
    assert has_element?(view, "#bank-skip")
  end

  test "while the bank connects, the way on goes to the plan and the bank keeps connecting" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    refute has_element?(view, "#bank-skip")

    view |> element("#bank-next") |> render_click()
    assert_patch(view, "/rejestracja/plan")
    assert {:ok, %{bank_state: :connecting, last_step: :bank}} = Core.get_onboarding_draft(token)
  end

  test "after skipping, coming back to the bank step offers the banks again and starts one" do
    {conn, token} = visitor()
    draft(token, %{bank_state: :skipped, last_step: :bank})
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    assert has_element?(view, "#bank-search")

    assert {:error, {:redirect, %{to: "https://bank.example/login"}}} =
             view |> element("#institution-#{@bank}") |> render_click()

    assert {:ok, %{bank_state: :connecting, bank_requisition_id: @requisition_id}} =
             Core.get_onboarding_draft(token)
  end

  test "a return with a made-up requisition claims nothing" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()

    for ref <- ["nie-uuid", Ecto.UUID.generate()] do
      returned = get(conn, "/rejestracja/bank/powrot/#{@bank}?ref=#{ref}")
      assert redirected_to(returned) == "/rejestracja/bank"
    end

    assert {:ok, %{bank_state: :connecting}} = Core.get_onboarding_draft(token)
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    assert has_element?(view, "#bank-next")
    refute has_element?(view, "#bank-notice")
  end

  test "a return the draft no longer waits for leaves it as the visitor left it" do
    # The visitor chose another bank meanwhile.
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    choose_another_bank(token)

    returned = get(conn, "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
    assert redirected_to(returned) == "/rejestracja/bank"
    assert {:ok, %{bank_state: :none}} = Core.get_onboarding_draft(token)

    # Another visitor skipped the bank meanwhile.
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    render_click(view, "pomin", %{})

    returned = get(conn, "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
    assert redirected_to(returned) == "/rejestracja/bank"
    assert {:ok, %{bank_state: :skipped}} = Core.get_onboarding_draft(token)
  end

  test "a failed return in a browser without the flow's cookie says the connection did not work" do
    {_conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    restub_status("RJ")

    returned = get(visitor_conn(), "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
    assert redirected_to(returned) == "/rejestracja/bank/polaczono?stan=blad"
    {:ok, view, _html} = live(recycle(returned), "/rejestracja/bank/polaczono?stan=blad")
    assert has_element?(view, "#step-bank-elsewhere")
    assert {:ok, %{bank_state: :failed}} = Core.get_onboarding_draft(token)
  end

  # While the consent is waited for, as after closing the bank's page, the visitor may pick another bank.
  test "while the bank connects the visitor can choose a bank again" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()
    {:ok, view, _html} = live(conn, "/rejestracja/bank")

    view |> element("#bank-again") |> render_click()
    # A second click that left before the list replaced the button.
    render_click(view, "wybierz-ponownie", %{"step" => "bank"})

    assert has_element?(view, "#bank-search")

    assert {:ok, %{bank_state: :none, bank_requisition_id: nil}} =
             Core.get_onboarding_draft(token)
  end

  test "back from the bank leads to KSeF, and back from the plan to the bank" do
    {conn, token} = visitor()
    draft(token)
    {:ok, view, _html} = live(conn, "/rejestracja/bank")

    view |> element("#bank-back") |> render_click()
    assert_patch(view, "/rejestracja/ksef")
    assert has_element?(view, "#step-ksef")

    view |> element("#ksef-skip") |> render_click()
    assert_patch(view, "/rejestracja/bank")
    view |> element("#bank-skip") |> render_click()
    assert_patch(view, "/rejestracja/plan")

    view |> element("#plan-back") |> render_click()
    assert_patch(view, "/rejestracja/bank")
    assert has_element?(view, "#bank-search")
  end

  test "a bank that answers after the visitor chose another bank does not undo the choice" do
    {conn, token} = visitor()
    token |> draft() |> sent_to_bank()

    # GoCardless answers the return late: meanwhile the visitor chose another bank.
    Req.Test.stub(:bank_data_requisition, fn conn ->
      choose_another_bank(token)
      Req.Test.json(conn, %{"status" => "LN", "accounts" => []})
    end)

    returned = get(conn, "/rejestracja/bank/powrot/#{@bank}?ref=#{@requisition_id}")
    assert redirected_to(returned) == "/rejestracja/bank"

    assert {:ok, %{bank_state: :none, bank_requisition_id: nil}} =
             Core.get_onboarding_draft(token)
  end

  test "a visitor who leaves the step before the stamp's timer fires is not moved by it" do
    {conn, token} = visitor()
    conn = connected_return(conn, token)
    {:ok, view, _html} = live(conn, "/rejestracja/bank")

    view |> element("#bank-back") |> render_click()
    assert_patch(view, "/rejestracja/ksef")

    # The timer the bank step set fires while the visitor is on KSeF.
    send(view.pid, @go_on)
    assert has_element?(view, "#step-ksef")
  end

  test "without the list of banks the step still offers the skip" do
    Req.Test.stub(:bank_data_institutions, &Plug.Conn.send_resp(&1, 500, ""))

    {conn, token} = visitor()
    draft(token)
    {:ok, view, _html} = live(conn, "/rejestracja/bank")
    refute has_element?(view, "#bank-results button")

    view |> element("#bank-skip") |> render_click()
    assert_patch(view, "/rejestracja/plan")
  end
end
