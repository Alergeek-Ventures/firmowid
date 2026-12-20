defmodule Firmowid.Billing.Workers.PaymentFailedWorker do
  @moduledoc """
  Tells an organization's admins that Stripe could not charge a payment for its subscription
  (`Firmowid.Billing.PaymentFailedEmail`). Stripe's own emails about failed payments and
  payments waiting for 3D Secure are switched off in the Stripe Dashboard, so this is the one
  the admins get.

  `Firmowid.Billing.StripeEvents` schedules it at once for every `invoice.payment_failed` of a
  subscription's invoice: Stripe sends that event both when the bank declines the card and when
  it waits for the payer to confirm the payment. There is one job per invoice and payment
  attempt, so a repeated event adds none, while each retry Stripe makes gets its own email. The
  job reads the invoice again and sends nothing once it is paid or void.
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 3,
    unique: [period: :infinity, keys: [:invoice_id, :attempt_count]]

  alias Firmowid.Billing
  alias Firmowid.Billing.PaymentFailedEmail
  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Core

  @doc "Schedules the email about a failed payment of a subscription's Stripe invoice."
  @spec schedule(Ash.UUID.t(), map()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def schedule(organization_id, %{"id" => invoice_id, "attempt_count" => attempt_count}) do
    %{organization_id: organization_id, invoice_id: invoice_id, attempt_count: attempt_count}
    |> new()
    |> Oban.insert()
  end

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"organization_id" => organization_id, "invoice_id" => invoice_id}}) do
    with {:ok, invoice} <-
           StripeTerms.request(:get, "/v1/invoices/#{invoice_id}", %{
             expand: [
               "parent.subscription_details.subscription",
               "payments.data.payment.payment_intent"
             ]
           }) do
      if invoice["status"] == "open",
        do: notify(organization_id, invoice),
        else: {:cancel, "the invoice is #{invoice["status"]} now"}
    end
  end

  defp notify(organization_id, invoice) do
    scope = Billing.scope(organization_id)
    %{"items" => %{"data" => [item]}} = invoice["parent"]["subscription_details"]["subscription"]

    with {:ok, {plan, _billing_period}} <- StripeTerms.plan_of(item["price"]),
         {:ok, organization} <- Core.get_organization(organization_id, scope: scope),
         {:ok, admins} <- Core.list_users(%{status: :active, role: :admin}, scope: scope),
         {:ok, _emails} <-
           PaymentFailedEmail.deliver(admins, organization, %{
             plan: plan,
             amount: StripeTerms.pln(invoice["amount_remaining"]),
             confirmation?: confirmation?(invoice),
             retry_on:
               invoice["next_payment_attempt"] &&
                 StripeTerms.warsaw_date(invoice["next_payment_attempt"]),
             pay_url: invoice["hosted_invoice_url"]
           }) do
      :ok
    else
      :error ->
        {:error, "Stripe invoice #{invoice["id"]} belongs to a subscription whose price is not a Firmowid plan"}

      {:error, error} ->
        {:error, error}
    end
  end

  # Stripe charges the subscription through the invoice's default payment; its PaymentIntent
  # waits for 3D Secure rather than for another card.
  defp confirmation?(%{"payments" => %{"data" => payments}}) do
    Enum.any?(payments, fn payment ->
      match?(
        %{
          "is_default" => true,
          "payment" => %{"payment_intent" => %{"status" => "requires_action"}}
        },
        payment
      )
    end)
  end
end
