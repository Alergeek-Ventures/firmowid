defmodule Firmowid.Billing.Subscription.Actions.Checkout do
  @moduledoc """
  Opens a Stripe Checkout Session for a paid plan: Stripe collects the card, the billing address
  and the tax id, and brings the buyer back to the `:success_url` argument (or to `:cancel_url`
  after a checkout left without completing it). Stripe's events find the organization through
  the customer.

  A purchase is refused for the organization that sells Firmowid (it has no Stripe customer), one
  that already pays and one whose plan was granted by hand. The first purchase starts with the
  free 60 days.

  A customer has one session to pay at a time, so two of them cannot both be paid into two
  subscriptions: a purchase opens its session, expires every open one but the newest, makes sure
  that none was paid meanwhile, and only then returns its URL. Of two purchases made at once one
  leads to an expired page.

  The subscription carries the customer's metadata, so its events find the organization even
  after its customer was deleted at Stripe, and PostHog links customers created before the
  metadata named the owner.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges
  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Billing.Subscription.Actions.TrialAvailable
  alias Firmowid.Billing.Subscription.Customer
  alias Firmowid.Core

  @trial_days 60

  @doc "Opens the Checkout Session and returns its URL."
  @spec run(Ash.ActionInput.t(), keyword(), Ash.Resource.Actions.Implementation.Context.t()) ::
          {:ok, String.t()} | {:error, term()}
  @impl true
  def run(input, _opts, context) do
    plan = Ash.ActionInput.get_argument(input, :plan)
    billing_period = Ash.ActionInput.get_argument(input, :billing_period)

    with {:ok, organization} <-
           Core.get_organization(
             context.tenant,
             Ash.Context.to_opts(context, load: [:plan_granted?, :owner])
           ),
         :ok <- check(organization),
         {:ok, customer_id} <- Customer.ensure(organization),
         {:ok, price} <- StripeTerms.price(plan, billing_period),
         {:ok, trial?} <- TrialAvailable.available?(organization),
         {:ok, %{"url" => url}} <-
           StripeTerms.request(
             :post,
             "/v1/checkout/sessions",
             params(input, organization, customer_id, price, trial?)
           ),
         :ok <- expire_older_sessions(customer_id),
         :ok <- check_not_subscribed(customer_id) do
      {:ok, url}
    end
  end

  defp check(organization) do
    cond do
      is_binary(organization.stripe_subscription_id) ->
        refuse_paying()

      organization.plan_granted? ->
        refuse(gettext_noop("This company's plan was granted, so there is nothing to buy."))

      true ->
        :ok
    end
  end

  defp refuse_paying,
    do: refuse(gettext_noop("This company already pays for a plan. Change it in the subscription settings."))

  defp refuse(message), do: {:error, InvalidChanges.exception(message: message)}

  # Listing after the session was opened shows it to every purchase that opens a later one, and
  # the order is the same for all of them, so they all keep the same session.
  defp expire_older_sessions(customer_id) do
    with {:ok, sessions} <-
           StripeTerms.list(&StripeTerms.request(:get, &1, &2), "/v1/checkout/sessions", %{
             customer: customer_id,
             status: :open
           }) do
      sessions
      |> Enum.sort_by(&{&1["created"], &1["id"]}, :desc)
      |> Enum.drop(1)
      |> Enum.reduce_while(:ok, fn %{"id" => session_id}, :ok ->
        case expire(session_id) do
          :ok -> {:cont, :ok}
          {:error, error} -> {:halt, {:error, error}}
        end
      end)
    end
  end

  # Stripe refuses to expire a session that another purchase has expired or the buyer has paid.
  defp expire(session_id) do
    with {:error, error} <-
           StripeTerms.request(:post, "/v1/checkout/sessions/#{session_id}/expire"),
         {:ok, %{"status" => "open"}} <-
           StripeTerms.request(:get, "/v1/checkout/sessions/#{session_id}") do
      {:error, error}
    else
      {:ok, _closed} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  # An earlier session may have been paid since `check/1`, before its event reached the organization.
  defp check_not_subscribed(customer_id) do
    with {:ok, subscriptions} <-
           StripeTerms.list(&StripeTerms.request(:get, &1, &2), "/v1/subscriptions", %{
             customer: customer_id
           }) do
      if Enum.any?(subscriptions, &(StripeTerms.lifecycle(&1["status"]) == :live)),
        do: refuse_paying(),
        else: :ok
    end
  end

  defp params(input, organization, customer_id, price, trial?) do
    trial = if trial?, do: %{trial_period_days: @trial_days}, else: %{}

    %{
      subscription_data: Map.put(trial, :metadata, Customer.metadata(organization)),
      mode: :subscription,
      # Plans are priced and invoiced in PLN. Stripe's Adaptive Pricing would let a buyer abroad
      # pay in their own currency, and the invoice would follow it.
      adaptive_pricing: %{enabled: false},
      customer: customer_id,
      locale: :pl,
      payment_method_types: [:card],
      line_items: [%{price: price["id"], quantity: 1}],
      # Stripe Tax computes the VAT of the subscription and its renewals from the buyer's address.
      automatic_tax: %{enabled: true},
      # Lets a buyer enter a promotion code created in the Stripe Dashboard.
      allow_promotion_codes: true,
      billing_address_collection: :required,
      tax_id_collection: %{enabled: true, required: :if_supported},
      customer_update: %{name: :auto, address: :auto},
      success_url: Ash.ActionInput.get_argument(input, :success_url),
      cancel_url: Ash.ActionInput.get_argument(input, :cancel_url)
    }
  end
end
