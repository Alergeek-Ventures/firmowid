defmodule Firmowid.Invoicing.Services.SalesInvoiceEmailSender do
  @moduledoc """
  Sends sales invoice emails and returns delivery outcome attributes.
  """

  use Gettext, backend: Firmowid.Gettext

  import Swoosh.Email

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.EmailRecipientEligibility
  alias Firmowid.Invoicing.Services.InvoiceUbl
  alias Firmowid.Invoicing.Services.Pdf
  alias Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilder
  alias Firmowid.Invoicing.Services.SalesInvoiceSharing
  alias Firmowid.Mailer
  alias Firmowid.Scope

  # Stored as a msgid on the delivery record and translated where it is shown.
  @generic_send_failure_message gettext_noop("Failed to send the email message")

  @doc """
  Sends a sales invoice email to its buyer, or to the third party with `third_party_id`, and
  returns attrs for the final delivery record.

  An invoice that `InvoiceUbl` covers, one for a company in another EU country, goes with its
  e-invoice file beside the PDF.

  Resend sends at most one email per `idempotency_key` within 24 hours.
  """
  @spec deliver(Ash.UUID.t(), atom(), Ash.UUID.t() | nil, String.t(), Scope.t()) ::
          {:ok, map()} | {:error, map(), term()} | {:cancel, term()}
  def deliver(sales_invoice_id, delivery_type, third_party_id, idempotency_key, %Scope{} = scope) do
    ash_opts = [scope: scope]

    delivery = %{
      sales_invoice_id: sales_invoice_id,
      sales_invoice_third_party_id: third_party_id,
      delivery_type: delivery_type
    }

    case SalesInvoice.by_id(
           sales_invoice_id,
           Keyword.put(ash_opts, :load, [
             :counterparty,
             :third_parties,
             :effective_amount_due,
             :outstanding_amount,
             :effective_due_date,
             :is_paid_on_issue,
             :is_correction,
             :is_corrected,
             :given_correction_shares
           ])
         ) do
      {:ok, nil} ->
        {:cancel, :sales_invoice_not_found}

      {:ok, invoice} ->
        send_invoice_email(invoice, delivery, idempotency_key, scope, ash_opts)

      {:error, reason} ->
        {:error, Map.merge(delivery, %{recipient_email: nil, error_message: @generic_send_failure_message}), reason}
    end
  end

  defp send_invoice_email(invoice, delivery, idempotency_key, scope, ash_opts) do
    case EmailRecipientEligibility.fetch_valid_recipient_email(
           invoice,
           delivery.sales_invoice_third_party_id,
           scope
         ) do
      {:ok, recipient_email} ->
        invoice
        |> send_invoice_email_to_valid_recipient(
          delivery.delivery_type,
          recipient_email,
          idempotency_key,
          scope,
          ash_opts
        )
        |> case do
          {:ok, attrs} -> {:ok, Map.merge(delivery, attrs)}
          {:error, attrs, reason} -> {:error, Map.merge(delivery, attrs), reason}
        end

      {:error, reason, recipient_email} ->
        {:error, Map.merge(delivery, %{recipient_email: recipient_email, error_message: reason}), reason}
    end
  end

  defp send_invoice_email_to_valid_recipient(invoice, delivery_type, recipient_email, idempotency_key, scope, ash_opts) do
    with {:ok, share_url} <- share_url(invoice, scope),
         {:ok, organization} <-
           Core.get_organization(invoice.organization_id, Keyword.put(ash_opts, :load, [:owner])),
         {:ok, pdf_binary} <-
           Pdf.generate(invoice,
             scope: scope,
             include_internal_note: false,
             firmowid_branding: Invoicing.firmowid_branding?(organization)
           ),
         {:ok, resend_response} <-
           deliver_email(
             invoice,
             organization,
             delivery_type,
             recipient_email,
             share_url,
             [pdf: pdf_binary] ++ e_invoice(invoice, delivery_type, ash_opts),
             idempotency_key,
             ash_opts
           ) do
      {:ok,
       %{
         sales_invoice_id: invoice.id,
         delivery_type: delivery_type,
         recipient_email: recipient_email,
         resend_email_id: resend_response.id
       }}
    else
      {:error, reason} ->
        {:error,
         %{
           sales_invoice_id: invoice.id,
           delivery_type: delivery_type,
           recipient_email: recipient_email,
           error_message: @generic_send_failure_message
         }, reason}
    end
  end

  # The public page does not open a collective correction, so its e-mail has no link.
  defp share_url(invoice, scope) do
    if SalesInvoice.collective_correction?(invoice),
      do: {:ok, nil},
      else: SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope)
  end

  # A reminder goes without the file: a client's program could book the same invoice again.
  defp e_invoice(invoice, :basic, ash_opts) do
    case InvoiceUbl.render(invoice, ash_opts) do
      {:ok, xml} -> [xml: xml]
      {:error, _not_covered} -> []
    end
  end

  defp e_invoice(_invoice, _delivery_type, _ash_opts), do: []

  defp deliver_email(invoice, organization, delivery_type, recipient_email, share_url, files, idempotency_key, ash_opts) do
    content =
      SalesInvoiceEmailContentBuilder.build(
        invoice,
        delivery_type,
        share_url,
        Invoicing.firmowid_branding?(organization),
        Keyword.has_key?(files, :xml),
        ash_opts
      )

    send_document(invoice, organization, recipient_email, content, files, idempotency_key)
  end

  @doc """
  Sends a document's built e-mail with its files to one recipient. The organization needs its
  `:owner` loaded, who gets the replies when the company has no address for invoices.
  """
  @spec send_document(
          SalesInvoice.t(),
          Core.Organization.t(),
          String.t(),
          {String.t(), String.t(), String.t()},
          [pdf: binary(), xml: binary()],
          String.t()
        ) :: {:ok, map()} | {:error, term()}
  def send_document(invoice, organization, recipient_email, {subject, text_body, html_body}, files, idempotency_key) do
    attachments =
      for {type, content} <- files do
        Swoosh.Attachment.new({:data, content},
          filename: "#{invoice.invoice_number || "faktura"}.#{type}",
          content_type: "application/#{type}"
        )
      end

    # The seller's name in front of Firmowid's own subdomain: the client sees who sent the
    # invoice, and the seller's mail domain needs no records for Resend. Replies go to the seller.
    new()
    |> from({sender_name(invoice.seller_display_name), "faktury@mail.firmowid.pl"})
    |> reply_to(organization.invoice_email || to_string(organization.owner.email))
    |> to(recipient_email)
    |> subject(subject)
    |> text_body(text_body)
    |> html_body(html_body)
    |> Map.put(:attachments, attachments)
    |> put_provider_option(:idempotency_key, idempotency_key)
    |> Mailer.deliver()
  end

  # Swoosh's Resend adapter writes the name in front of the address as it is, so a comma, a
  # quote or a line break in a company name would break the header; a quoted string on one
  # line keeps it one name.
  defp sender_name(seller) do
    name = seller |> String.replace(~r/\s+/, " ") |> String.replace(["\\", "\""], &("\\" <> &1))
    ~s("#{name} via Firmowid")
  end
end
