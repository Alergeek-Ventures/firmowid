defmodule Firmowid.Billing.StripeRaceTest do
  @moduledoc """
  Two events or two purchases of one organization that overlap: what the second one does between
  a Stripe answer of the first and its next step must not leave a plan nobody pays for, or two
  checkouts to pay.
  """

  # The Stripe below replaces the HTTP client of the whole application.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.BillingFixtures

  alias Ash.Error.Invalid
  alias Firmowid.Billing
  alias Firmowid.Billing.StripeEvents
  alias Firmowid.Core
  alias Firmowid.Scope

  defmodule Stripe do
    @moduledoc false
    # Keeps one subscription and the Checkout Sessions in the process of the test. `overlap/3` runs
    # a function once, when a request arrives for the nth time: a read then answers with the state
    # from before it, a write is applied after it.

    def put(key, value), do: Process.put({__MODULE__, key}, value)
    def get(key, default \\ nil), do: Process.get({__MODULE__, key}, default)

    def overlap(request, nth \\ 1, fun), do: put(:overlap, {request, nth, fun})

    def sessions(status), do: Enum.filter(get(:sessions, []), &(&1["status"] == status))

    # Called by `Stripe.API` in place of `:hackney.request/5`.
    def request(method, url, _headers, _body, _opts) do
      request = {method, URI.parse(url).path}

      {status, answer} =
        if method == :get do
          answer = answer(request)
          run_overlap(request)
          answer
        else
          run_overlap(request)
          answer(request)
        end

      {:ok, status, [], Jason.encode!(answer)}
    end

    defp run_overlap(request) do
      case get(:overlap) do
        {^request, 1, fun} ->
          put(:overlap, nil)
          fun.()

        {^request, nth, fun} ->
          put(:overlap, {request, nth - 1, fun})

        _other ->
          :ok
      end
    end

    defp answer({:get, "/v1/subscriptions"}), do: {200, %{"data" => List.wrap(get(:subscription))}}

    defp answer({:get, "/v1/subscriptions/" <> _id}), do: {200, get(:subscription)}
    defp answer({:get, "/v1/prices"}), do: {200, %{"data" => [%{"id" => "price_test"}]}}

    defp answer({:get, "/v1/checkout/sessions"}), do: {200, %{"data" => Enum.reverse(sessions("open"))}}

    defp answer({:get, "/v1/checkout/sessions/" <> id}), do: {200, Enum.find(get(:sessions, []), &(&1["id"] == id))}

    defp answer({:post, "/v1/checkout/sessions"}) do
      number = length(get(:sessions, [])) + 1

      session = %{
        "id" => "cs_#{number}",
        "created" => number,
        "status" => "open",
        "url" => "https://checkout.test/cs_#{number}"
      }

      put(:sessions, get(:sessions, []) ++ [session])
      {200, session}
    end

    defp answer({:post, "/v1/checkout/sessions/" <> rest}) do
      [id, "expire"] = String.split(rest, "/")

      if Enum.any?(sessions("open"), &(&1["id"] == id)) do
        close(id, "expired")
        {200, %{"id" => id}}
      else
        {400,
         %{
           "error" => %{"type" => "invalid_request_error", "message" => "The session is not open"}
         }}
      end
    end

    def close(id, status) do
      put(
        :sessions,
        Enum.map(get(:sessions), &if(&1["id"] == id, do: %{&1 | "status" => status}, else: &1))
      )
    end
  end

  setup do
    previous = Application.fetch_env(:stripity_stripe, :http_module)
    Application.put_env(:stripity_stripe, :http_module, Stripe)

    on_exit(fn ->
      case previous do
        {:ok, module} -> Application.put_env(:stripity_stripe, :http_module, module)
        :error -> Application.delete_env(:stripity_stripe, :http_module)
      end
    end)

    admin = admin_fixture()
    org_id = admin.member.organization_id
    %{org_id: org_id, scope: %Scope{actor: admin, tenant: org_id}}
  end

  # An event reads the subscription three times: to find the organization, to save, and to check
  # what it saved. The other change runs from start to end at each of them.
  for read <- 1..3 do
    describe "during read #{read} of an older event" do
      @describetag read: read

      test "a cancellation leaves the organization on Free", %{org_id: org_id, read: read} do
        # The older event also switches the plan, to Firma.
        subscribed!(org_id, %{stripe_customer_id: "cus_1", stripe_subscription_id: "sub_1"})
        cancel_during(read, org_id)

        assert :ok = StripeEvents.handle(event("customer.subscription.updated"))
        assert %{billing_plan: :free, stripe_subscription_id: nil} = organization(org_id)
      end

      test "a cancellation leaves an organization that did not follow it yet on Free", %{
        org_id: org_id,
        read: read
      } do
        cancel_during(read, org_id)

        assert :ok = StripeEvents.handle(event("customer.subscription.created"))
        assert %{billing_plan: :free, stripe_subscription_id: nil} = organization(org_id)
      end

      test "a plan set by hand stays", %{org_id: org_id, read: read} do
        subscribed!(org_id, %{
          billing_plan: :firma,
          stripe_customer_id: "cus_1",
          stripe_subscription_id: "sub_1"
        })

        Stripe.put(:subscription, subscription(org_id, "active"))

        # As `:update_billing_plan` leaves it, having cancelled the subscription at Stripe.
        Stripe.overlap({:get, "/v1/subscriptions/sub_1"}, read, fn ->
          Stripe.put(:subscription, subscription(org_id, "canceled"))

          org_id
          |> organization()
          |> Ash.Seed.update!(%{billing_plan: :przedsiebiorca, stripe_subscription_id: nil})
        end)

        assert :ok = StripeEvents.handle(event("customer.subscription.updated"))

        assert %{billing_plan: :przedsiebiorca, stripe_subscription_id: nil} =
                 organization(org_id)
      end
    end
  end

  describe "two purchases at once" do
    setup %{org_id: org_id} do
      org_id |> organization() |> Ash.Seed.update!(%{stripe_customer_id: "cus_1"})
      :ok
    end

    test "leave one checkout open, which one of them leads to", %{scope: scope} do
      assert {:ok, _url} = start(scope)

      # Each step at which the other purchase can run from start to end.
      for step <- [:open, :list, :expire] do
        [%{"id" => left_open}] = Stripe.sessions("open")

        request =
          case step do
            :open -> {:post, "/v1/checkout/sessions"}
            :list -> {:get, "/v1/checkout/sessions"}
            :expire -> {:post, "/v1/checkout/sessions/#{left_open}/expire"}
          end

        Stripe.overlap(request, fn -> send(self(), {:other, start(scope)}) end)

        assert {:ok, url} = start(scope)
        assert_received {:other, {:ok, other_url}}

        assert [%{"url" => open_url}] = Stripe.sessions("open")
        assert open_url in [url, other_url]
      end
    end

    test "never lead a buyer to the other one's offer", %{scope: scope} do
      newer = %{
        "id" => "cs_z",
        "created" => 2,
        "status" => "open",
        "url" => "https://checkout.test/yearly"
      }

      Stripe.overlap({:get, "/v1/prices"}, fn -> Stripe.put(:sessions, [newer]) end)

      assert {:ok, url} = start(scope)
      refute url == newer["url"]
    end

    test "are refused when an earlier one is paid while the next one opens", %{
      org_id: org_id,
      scope: scope
    } do
      assert {:ok, _url} = start(scope)

      Stripe.overlap({:post, "/v1/checkout/sessions"}, fn ->
        Stripe.close("cs_1", "complete")
        Stripe.put(:subscription, subscription(org_id, "trialing"))
      end)

      assert {:error, %Invalid{} = error} = start(scope)
      assert Exception.message(error) =~ "already pays for a plan"
    end

    test "are refused when the other one has been paid meanwhile", %{org_id: org_id, scope: scope} do
      assert {:ok, _url} = start(scope)
      [%{"id" => paid}] = Stripe.sessions("open")

      Stripe.overlap({:post, "/v1/checkout/sessions/#{paid}/expire"}, fn ->
        Stripe.close(paid, "complete")
        Stripe.put(:subscription, subscription(org_id, "trialing"))
      end)

      assert {:error, %Invalid{} = error} = start(scope)
      assert Exception.message(error) =~ "already pays for a plan"
    end
  end

  defp cancel_during(read, org_id) do
    Stripe.put(:subscription, subscription(org_id, "active"))

    Stripe.overlap({:get, "/v1/subscriptions/sub_1"}, read, fn ->
      Stripe.put(:subscription, subscription(org_id, "canceled"))
      assert :ok = StripeEvents.handle(event("customer.subscription.deleted"))
    end)
  end

  defp start(scope) do
    Billing.start_subscription(
      %{
        plan: :firma,
        billing_period: :monthly,
        success_url: "https://app.test/abonament/powrot",
        cancel_url: "https://app.test/limit-planu"
      },
      scope: scope
    )
  end

  defp subscription(org_id, status) do
    %{
      "id" => "sub_1",
      "status" => status,
      "metadata" => %{"organization_id" => org_id},
      "customer" => %{"id" => "cus_1"},
      "items" => %{"data" => [%{"price" => %{"lookup_key" => "firmowid_firma_monthly"}}]}
    }
  end

  defp event(type), do: %{"type" => type, "data" => %{"object" => %{"id" => "sub_1"}}}

  defp organization(org_id), do: Core.get_organization!(org_id, authorize?: false)
end
