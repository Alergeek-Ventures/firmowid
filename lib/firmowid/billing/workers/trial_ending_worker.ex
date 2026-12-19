defmodule Firmowid.Billing.Workers.TrialEndingWorker do
  @moduledoc """
  Reminds an organization's admins a week before the free trial of its Stripe subscription
  ends (`Firmowid.Billing.TrialEndingEmail`). Stripe's own trial reminder is switched off in
  the Stripe Dashboard, so this is the one card networks require before the first charge.

  `Firmowid.Billing.StripeEvents.sync/1` schedules it for 09:00 in Poland seven days before the
  day the trial ends, or at once when that moment has passed. There is one job per subscription
  and trial end, so later events about the same trial add none. A trial moved to another day
  gets a job of its own; when it runs, the job reads the subscription again and sends nothing
  unless it still trials until the same moment and Stripe does not end it with the trial. Such
  a job is cancelled rather than completed, so an event that undoes the cancellation schedules
  the reminder again.
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 3,
    unique: [period: :infinity, keys: [:subscription_id, :trial_end]]

  alias Firmowid.Billing
  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Billing.TrialEndingEmail
  alias Firmowid.Core

  @days_before 7

  @doc "Schedules the reminder about the trial of a trialing Stripe subscription."
  @spec schedule(Ash.UUID.t(), map()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def schedule(organization_id, %{"id" => subscription_id, "trial_end" => trial_end}) do
    remind_at =
      trial_end
      |> StripeTerms.warsaw_date()
      |> Date.add(-@days_before)
      |> DateTime.new!(~T[09:00:00], "Europe/Warsaw")

    %{organization_id: organization_id, subscription_id: subscription_id, trial_end: trial_end}
    |> new(scheduled_at: remind_at)
    |> Oban.insert()
  end

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{
        args: %{"organization_id" => organization_id, "subscription_id" => subscription_id, "trial_end" => trial_end}
      }) do
    with {:ok, stripe} <- StripeTerms.request(:get, "/v1/subscriptions/#{subscription_id}") do
      if still_ends?(stripe, trial_end),
        do: remind(organization_id, stripe),
        else: {:cancel, "the trial no longer ends at this moment with a payment"}
    end
  end

  # Stripe ends a subscription with its trial either by `cancel_at_period_end` or by a
  # `cancel_at` at that moment; then nothing is charged.
  defp still_ends?(stripe, trial_end) do
    stripe["status"] == "trialing" and stripe["trial_end"] == trial_end and
      stripe["cancel_at_period_end"] == false and is_nil(stripe["cancel_at"])
  end

  defp remind(organization_id, %{"items" => %{"data" => [item]}} = stripe) do
    scope = Billing.scope(organization_id)

    with {:ok, {plan, billing_period}} <- StripeTerms.plan_of(item["price"]),
         # The invoice Stripe issues when the trial ends, with promotion codes and the
         # customer's balance applied.
         {:ok, invoice} <-
           StripeTerms.request(:post, "/v1/invoices/create_preview", %{subscription: stripe["id"]}),
         {:ok, organization} <- Core.get_organization(organization_id, scope: scope),
         {:ok, admins} <- Core.list_users(%{status: :active, role: :admin}, scope: scope),
         {:ok, _emails} <-
           TrialEndingEmail.deliver(admins, organization, %{
             plan: plan,
             billing_period: billing_period,
             amount: StripeTerms.pln(invoice["amount_due"]),
             charge_on: StripeTerms.warsaw_date(stripe["trial_end"])
           }) do
      :ok
    else
      :error ->
        {:error, "Stripe subscription #{stripe["id"]} has a price that is not a Firmowid plan"}

      {:error, error} ->
        {:error, error}
    end
  end
end
