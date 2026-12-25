defmodule Firmowid.Invoicing.Services.ProFormaEmailSender do
  @moduledoc "Sends a pro forma to the client as a PDF attached to `Firmowid.Invoicing.ProFormaEmail`."

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaEmail
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.SalesInvoice.EmailRecipientEligibility
  alias Firmowid.Invoicing.Services.ProFormaPdf
  alias Firmowid.Invoicing.Services.SalesInvoiceEmailSender
  alias Firmowid.Scope

  @doc """
  Sends the pro forma to its counterparty's address, or else to the buyer's address it states, and
  returns that address.

  Resend sends at most one e-mail per `idempotency_key` within 24 hours.
  """
  @spec deliver(ProFormaInvoice.t(), String.t(), Scope.t()) ::
          {:ok, String.t()} | {:error, String.t() | nil, term()}
  def deliver(%ProFormaInvoice{} = pro_forma, idempotency_key, %Scope{} = scope) do
    document = Document.from_pro_forma(pro_forma)

    case EmailRecipientEligibility.fetch_valid_recipient_email(document, scope) do
      {:ok, recipient} ->
        with {:ok, organization} <-
               Core.get_organization(pro_forma.organization_id, scope: scope, load: [:owner]),
             {:ok, pdf} <- ProFormaPdf.generate(pro_forma, organization, scope),
             {:ok, _response} <-
               send_email(document, organization, recipient, pdf, idempotency_key) do
          {:ok, recipient}
        else
          {:error, reason} -> {:error, recipient, reason}
        end

      {:error, reason, recipient} ->
        {:error, recipient, reason}
    end
  end

  defp send_email(document, organization, recipient, pdf, idempotency_key) do
    content = ProFormaEmail.build(document, Invoicing.firmowid_branding?(organization))

    SalesInvoiceEmailSender.send_document(
      document,
      organization,
      recipient,
      content,
      [pdf: pdf],
      idempotency_key
    )
  end
end
