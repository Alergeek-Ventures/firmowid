defmodule Firmowid.Invoicing.Actions.SendInvoiceEmail do
  @moduledoc """
  Queues the e-mail with an issued sales invoice to its buyer when a user asks for it.

  It is the e-mail Firmowid sends by itself after issuing, for the same invoices and to the same
  address. The caller names that address: when it has changed since the user approved it, nothing
  is sent. `EmailRequestLimits` bounds how often a user can ask.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Dispatchers.Email
  alias Firmowid.Invoicing.SalesInvoice.EmailRecipientEligibility
  alias Firmowid.Invoicing.SalesInvoice.EmailRequestLimits
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl true
  def run(input, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    %{invoice_id: id, recipient_email: requested} = input.arguments

    with {:ok, invoice} <- SalesInvoice.by_id(id, scope: scope, not_found_error?: true),
         {:ok, recipient} <- recipient(invoice, requested, scope),
         :ok <- EmailRequestLimits.claim(invoice, context.actor.id, processor(scope)),
         {:ok, :dispatched} <- Email.send_document(invoice, processor(scope)) do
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
  Whether the limits let the user send the invoice after the `earlier` ones, given by their ids, or
  why not, in the user's language.
  """
  @spec limit(SalesInvoice.t(), [Ash.UUID.t()], Scope.t()) ::
          :ok | {:limited, String.t()} | {:error, term()}
  def limit(invoice, earlier, scope), do: EmailRequestLimits.check(invoice, earlier, processor(scope))

  @doc """
  The address the invoice would be e-mailed to, or why it would not be sent to the `requested` one,
  as a msgid.
  """
  @spec recipient(SalesInvoice.t(), String.t(), Scope.t()) ::
          {:ok, String.t()} | {:refused, String.t()}
  def recipient(%{ksef_number: nil, ksef_offline_xml: nil, ksef_exemption: nil}, _requested, _scope),
    do:
      {:refused, gettext_noop("Only an invoice accepted by KSeF, issued offline or issued outside KSeF can be e-mailed.")}

  def recipient(invoice, requested, scope) do
    case EmailRecipientEligibility.fetch_valid_recipient_email(invoice, scope) do
      {:ok, email} ->
        if String.downcase(email) == requested |> String.trim() |> String.downcase(),
          do: {:ok, email},
          else:
            {:refused,
             gettext_noop(
               "The invoice is e-mailed to the counterparty's address, or to the buyer's on the invoice when the counterparty has none. This is another address: change it there first."
             )}

      {:error, reason, _email} ->
        {:refused, reason}
    end
  end

  # Members neither queue deliveries nor write or read the counted requests themselves.
  defp processor(scope),
    do: %Scope{actor: %SystemActor{org_id: scope.tenant, role: :sales_invoice_processor}, tenant: scope.tenant}
end
