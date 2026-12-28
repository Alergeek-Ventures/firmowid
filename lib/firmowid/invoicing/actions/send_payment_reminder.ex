defmodule Firmowid.Invoicing.Actions.SendPaymentReminder do
  @moduledoc """
  Queues the payment reminder e-mail for an overdue sales invoice to its buyer when a user
  asks for it.

  The invoice must wait for an overdue payment, by the same rule as the written reminder
  (`PaymentReminder.overdue_invoice/2`). The caller names the buyer's address: when it has
  changed since the user approved it, nothing is sent. A reminder already sent to that
  address today refuses again, and `EmailRequestLimits` bounds how often a user can ask.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Invoicing.Actions.PaymentReminder
  alias Firmowid.Invoicing.Actions.SendInvoiceEmail
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Email
  alias Firmowid.Invoicing.SalesInvoice.EmailRequestLimits
  alias Firmowid.Invoicing.SalesInvoiceEmailDelivery
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl true
  def run(input, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    %{invoice_id: id, recipient_email: requested} = input.arguments

    with {:ok, invoice} <- PaymentReminder.overdue_invoice(id, scope),
         {:ok, recipient} <- SendInvoiceEmail.recipient(invoice, requested, scope),
         :ok <- sent_today(invoice, recipient, scope),
         :ok <- EmailRequestLimits.claim(invoice, context.actor.id, processor(scope)),
         {:ok, :dispatched} <- Email.send_reminder(invoice, processor(scope)) do
      {:ok, %{invoice_id: invoice.id, recipient_email: recipient}}
    else
      {:refused, reason} ->
        {:error, InvalidArgument.exception(field: :recipient_email, message: reason)}

      {:limited, reason} ->
        {:error, InvalidArgument.exception(field: :invoice_id, message: reason)}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Whether the limits let the user send the reminder after the `earlier` ones, given by their ids, or
  why not, in the user's language.
  """
  @spec limit(SalesInvoice.t(), [Ash.UUID.t()], Scope.t()) ::
          :ok | {:limited, String.t()} | {:error, term()}
  def limit(invoice, earlier, scope), do: EmailRequestLimits.check(invoice, earlier, processor(scope))

  @doc """
  Whether a reminder was already sent to `recipient` today (in Poland), or why another one
  would not be sent, as a msgid.
  """
  @spec sent_today(SalesInvoice.t(), String.t(), Scope.t()) ::
          :ok | {:refused, String.t()} | {:error, term()}
  def sent_today(invoice, recipient, scope) do
    case SalesInvoiceEmailDelivery.list(
           %{sales_invoice_id: invoice.id, delivery_type: :reminder, status: :sent},
           scope: processor(scope)
         ) do
      {:ok, deliveries} ->
        today = LocalDate.today()
        address = recipient |> String.trim() |> String.downcase()

        if Enum.any?(deliveries, fn delivery ->
             String.downcase(to_string(delivery.recipient_email)) == address &&
               sent_on?(delivery, today)
           end) do
          {:refused, gettext_noop("A payment reminder was already sent to this address today.")}
        else
          :ok
        end

      {:error, error} ->
        {:error, error}
    end
  end

  defp sent_on?(delivery, today) do
    case delivery.sent_at || delivery.inserted_at do
      %DateTime{} = sent_at -> LocalDate.of(sent_at) == today
      _no_moment -> false
    end
  end

  # Members neither queue deliveries nor write or read the counted requests themselves.
  defp processor(scope),
    do: %Scope{actor: %SystemActor{org_id: scope.tenant, role: :sales_invoice_processor}, tenant: scope.tenant}
end
