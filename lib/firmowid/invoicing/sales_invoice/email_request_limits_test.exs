defmodule Firmowid.Invoicing.SalesInvoice.EmailRequestLimitsTest do
  @moduledoc """
  The limits of invoices e-mailed on request, which keep Firmowid from being used for spam.
  """

  # The race needs independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Ecto.Query, only: [where: 3]
  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.LockRace
  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Communication
  alias Firmowid.Invoicing.SalesInvoiceEmailRequest
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  describe "requests" do
    setup do
      owner = admin_fixture(%{plan: :przedsiebiorca})
      scope = Scope.new!(owner, owner.member.organization_id)
      founded(scope, 31)
      %{owner: owner, scope: scope}
    end

    test "one invoice leaves once in 24 hours, also to another address, and records who asked", %{
      owner: owner,
      scope: scope
    } do
      client = valid_counterparty_fixture!(owner, %{email: "first@example.com"})
      invoice = seed_invoice(scope, %{counterparty_id: client.id})

      assert {:ok, _result} = send_email(invoice, scope, "first@example.com")
      assert [%{requested_by_id: requested_by_id}] = requests(invoice, scope)
      assert requested_by_id == owner.id

      Ash.Seed.update!(client, %{email: "second@example.com"})
      assert {:error, error} = send_email(invoice, scope, "second@example.com")
      assert Exception.message(error) =~ local_time(1, :day)
      assert [_only_request] = requests(invoice, scope)

      assert {:ok, _result} = scope |> seed_invoice() |> send_email(scope)
    end

    test "one invoice leaves three times in total", %{scope: scope} do
      invoice = seed_invoice(scope)
      for days <- 2..3, do: seed_request(invoice, days * 24)
      assert {:ok, _result} = send_email(invoice, scope)

      invoice = seed_invoice(scope)
      for days <- 2..4, do: seed_request(invoice, days * 24)
      assert {:error, _limited} = send_email(invoice, scope)
    end

    test "a company sends 20 in 24 hours, and the next one when the oldest of them is a day old",
         %{
           scope: scope
         } do
      for hour <- 1..19, do: scope |> seed_invoice() |> seed_request(hour)
      scope |> seed_invoice() |> seed_request(25)
      assert {:ok, _result} = scope |> seed_invoice() |> send_email(scope)

      assert {:error, error} = scope |> seed_invoice() |> send_email(scope)
      assert Exception.message(error) =~ local_time(24 - 19, :hour)
    end

    test "a new company sends three in 24 hours, only invoices KSeF accepted", %{scope: scope} do
      founded(scope, 29)
      offline = seed_invoice(scope, %{ksef_number: nil, ksef_offline_xml: "<Faktura/>"})

      assert {:error, error} = send_email(offline, scope)
      assert Exception.message(error) =~ local_time(1, :day)
      assert requests(offline, scope) == []

      outside_ksef =
        seed_invoice(scope, %{
          ksef_number: nil,
          ksef_exemption: :consumer,
          locked_at: DateTime.utc_now(),
          buyer_type: :individual
        })

      assert {:error, error} = send_email(outside_ksef, scope)
      assert Exception.message(error) =~ local_time(1, :day)
      refute Exception.message(error) =~ "once KSeF accepts it"

      for _accepted <- 1..3,
          do: assert({:ok, _result} = scope |> seed_invoice() |> send_email(scope))

      assert {:error, _limited} = scope |> seed_invoice() |> send_email(scope)

      founded(scope, 31)
      assert {:ok, _result} = send_email(offline, scope)
      assert {:ok, _result} = send_email(outside_ksef, scope)
    end

    test "a failed delivery still counts, and a refused request does not", %{scope: scope} do
      invoice = seed_invoice(scope)
      assert {:error, _reason} = send_email(invoice, scope, "other@example.com")
      assert requests(invoice, scope) == []

      assert {:ok, _result} = send_email(invoice, scope)

      seed_email_delivery!(invoice, %{
        delivery_type: :basic,
        status: :failed,
        failed_at: DateTime.utc_now()
      })

      assert {:error, _limited} = send_email(invoice, scope)
    end

    test "e-mails Firmowid sends by itself neither count nor stop at the limits", %{scope: scope} do
      founded(scope, 1)

      for _automatic <- 1..4 do
        seed_email_delivery!(seed_invoice(scope), %{
          delivery_type: :basic,
          status: :sent,
          sent_at: DateTime.utc_now()
        })
      end

      invoice = seed_invoice(scope, %{should_send_emails: true})
      assert {:ok, _result} = send_email(invoice, scope)

      for _requested <- 1..2,
          do: assert({:ok, _result} = scope |> seed_invoice() |> send_email(scope))

      assert {:error, _limited} = scope |> seed_invoice() |> send_email(scope)

      automatic = seed_invoice(scope, %{should_send_emails: true})

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:ok, :dispatched} =
                 Communication.dispatch(automatic, :ksef_confirmed, processor(scope))

        assert_enqueued_email_job(automatic, :basic)

        assert {:ok, :dispatched} =
                 Communication.dispatch(invoice, :overdue_reminder, processor(scope))

        assert_enqueued_email_job(invoice, :reminder)
      end)

      assert requests(automatic, scope) == []
    end
  end

  test "requests at the same time cannot pass the limit together" do
    {scope, [first, second]} =
      Sandbox.unboxed_run(Repo, fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        scope = Scope.new!(owner, owner.member.organization_id)
        for _sent <- 1..2, do: scope |> seed_invoice() |> seed_request(1)
        {scope, for(_waiting <- 1..2, do: seed_invoice(scope))}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        Oban.Job
        |> where([job], job.args["organization_id"] == ^scope.tenant)
        |> Repo.delete_all(prefix: "oban")

        assert {:ok, :ok} =
                 Repo.transaction(fn ->
                   Core.destroy_user_in_transaction(with_session_claims(scope.actor))
                 end)
      end)
    end)

    # Oban reads its mode also from the process that started the tasks.
    Oban.Testing.with_testing_mode(:manual, fn ->
      # The first request locked the company and has not counted yet.
      winner =
        paused(["\"organizations\"", "FOR NO KEY UPDATE"], fn -> send_email(first, scope) end)

      loser = blocked(fn -> send_email(second, scope) end)

      assert {:ok, {:ok, _result}} = resume(winner)
      assert {:error, _limited} = Task.await(loser, 10_000)
    end)
  end

  defp send_email(invoice, scope, address \\ "client@example.com") do
    Oban.Testing.with_testing_mode(:manual, fn ->
      Invoicing.send_sales_invoice_email(invoice.id, address, scope: scope)
    end)
  end

  defp seed_invoice(scope, attributes \\ %{}) do
    number = System.unique_integer([:positive])

    Ash.Seed.seed!(
      SalesInvoice,
      Map.merge(
        %{
          organization_id: scope.tenant,
          invoice_number: "FV/#{number}",
          ksef_number: "KSEF-#{number}",
          seller_display_name: "Test Organization",
          buyer_email: "client@example.com",
          issue_date: ~D[2026-01-05],
          currency: "PLN"
        },
        attributes
      )
    )
  end

  defp seed_request(invoice, hours_ago) do
    Ash.Seed.seed!(SalesInvoiceEmailRequest, %{
      organization_id: invoice.organization_id,
      sales_invoice_id: invoice.id,
      inserted_at: ago(hours_ago, :hour)
    })
  end

  defp requests(invoice, scope),
    do: SalesInvoiceEmailRequest.list_counted!(invoice.id, DateTime.utc_now(), scope: processor(scope))

  defp founded(scope, days_ago) do
    scope.tenant
    |> Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{inserted_at: ago(days_ago, :day)})
  end

  defp ago(amount, unit), do: DateTime.utc_now() |> DateTime.add(-amount, unit) |> DateTime.truncate(:second)

  # Without the minutes, which may turn while the test runs.
  defp local_time(amount, unit) do
    DateTime.utc_now()
    |> DateTime.add(amount, unit)
    |> DateTime.shift_zone!("Europe/Warsaw")
    |> Calendar.strftime("%d.%m.%Y ")
  end

  defp processor(scope),
    do: %Scope{actor: %SystemActor{org_id: scope.tenant, role: :sales_invoice_processor}, tenant: scope.tenant}
end
