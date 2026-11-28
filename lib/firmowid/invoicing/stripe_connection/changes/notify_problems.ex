defmodule Firmowid.Invoicing.StripeConnection.Changes.NotifyProblems do
  @moduledoc """
  E-mails the company's admins the Stripe payments that got no invoice (`:untaxed`, `:failed`)
  and the refunds that got no correction (`:manual`, `:failed`) since the last e-mail, in one
  e-mail, and marks them told.

  The e-mail goes out only on a plan with e-mail notifications; on another plan they are marked
  told all the same, so a later plan change does not send a backlog. The inbox shows them either
  way. A failed e-mail marks nothing, so the next attempt sends them again.
  """

  use Ash.Resource.Change

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Invoicing.StripeEmails
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Invoicing.StripeRefund
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, connection ->
      scope = scope(connection, :stripe_invoicing)

      with {:ok, payments} <- untold(StripePayment, [:untaxed, :failed], scope),
           {:ok, refunds} <- untold(StripeRefund, [:manual, :failed], scope),
           {:ok, refunds} <- Ash.load(refunds, :stripe_payment, scope: scope),
           {:ok, refunds} <-
             Ash.load(refunds, [stripe_payment: :sales_invoice],
               scope: scope(connection, :sales_invoice_processor),
               lazy?: true
             ),
           :ok <- tell(connection, payments, refunds, scope),
           :ok <- mark_told(payments ++ refunds, scope) do
        {:ok, connection}
      end
    end)
  end

  defp untold(resource, statuses, scope) do
    resource
    |> Ash.Query.filter(status in ^statuses and is_nil(notified_at))
    |> Ash.read(scope: scope)
  end

  defp tell(_connection, [], [], _scope), do: :ok

  defp tell(connection, payments, refunds, scope) do
    with {:ok, organization} <-
           Core.get_organization(connection.organization_id,
             scope: scope(connection, :sales_invoice_processor)
           ) do
      if PlanCatalog.includes?(organization.billing_plan, :ksef_invoice_emails) do
        with {:ok, admins} <- Core.list_users(%{status: :active, role: :admin}, scope: scope),
             {:ok, _email} <-
               StripeEmails.deliver_problems(admins, organization, payments, refunds) do
          :ok
        end
      else
        :ok
      end
    end
  end

  defp mark_told(records, scope) do
    Enum.reduce_while(records, :ok, fn record, :ok ->
      case record
           |> Ash.Changeset.for_update(:mark_notified, %{}, scope: scope)
           |> Ash.update() do
        {:ok, _record} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp scope(connection, role) do
    Scope.new!(
      %SystemActor{org_id: connection.organization_id, role: role},
      connection.organization_id
    )
  end
end
