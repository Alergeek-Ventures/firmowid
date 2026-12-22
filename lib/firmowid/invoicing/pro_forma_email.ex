defmodule Firmowid.Invoicing.ProFormaEmail do
  @moduledoc """
  The e-mail that brings a pro forma to the client: what to pay, by when and to which account, with
  the PDF attached. It is written in the document's language, not in the one of whoever issued it.
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilder

  @doc """
  Builds the subject, the text and the HTML of the e-mail about a pro forma's document
  (`Firmowid.Invoicing.ProFormaInvoice.Document`). Without `firmowid_branding` it leaves out the
  note that the pro forma was issued in Firmowid.
  """
  @spec build(SalesInvoice.t(), boolean()) :: {String.t(), String.t(), String.t()}
  def build(document, firmowid_branding) do
    language = SalesInvoiceEmailContentBuilder.content_language(document)

    in_language(language, fn lang ->
      seller = document.seller_display_name

      assigns = %{
        lang: lang,
        title: gettext("Pro forma invoice %{number}", number: document.invoice_number),
        intro: intro(seller),
        preheader: preheader(document, lang),
        payment: payment_rows(document, lang),
        transfer: transfer_rows(SalesInvoiceEmailContentBuilder.transfer(document, seller, language)),
        reply: reply(seller),
        firmowid_branding: firmowid_branding,
        signup_url: url(~p"/zarejestruj")
      }

      {assigns.title, text(assigns), html(assigns)}
    end)
  end

  defp html(assigns) do
    to_html(~H"""
    <.letter title={@title} preheader={@preheader} lang={@lang}>
      <.paragraph margin_bottom={16}>{@intro}</.paragraph>
      <.detail_row :for={{label, value} <- @payment} label={label} value={value} />
      <%= if @transfer != [] do %>
        <.heading margin="32px 0 8px">{gettext("Bank transfer details")}</.heading>
        <.detail_row :for={{label, value} <- @transfer} label={label} value={value} />
      <% end %>
      <:footer>
        <.footer_line>{@reply}</.footer_line>
        <.footer_line :if={@firmowid_branding} margin_bottom={0}>
          {gettext("The pro forma was issued in Firmowid.")}
          <.footer_link href={@signup_url}>{gettext("Create an account")}</.footer_link>
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp text(assigns) do
    transfer =
      if assigns.transfer == [],
        do: "",
        else: "\n#{gettext("Bank transfer details")}\n#{rows_text(assigns.transfer)}\n"

    """
    #{assigns.title}

    #{assigns.intro}

    #{rows_text(assigns.payment)}
    #{transfer}
    #{assigns.reply}
    """
  end

  defp rows_text(rows), do: Enum.map_join(rows, "\n", fn {label, value} -> "#{label}: #{value}" end)

  defp intro(nil), do: gettext("The pro forma invoice is attached as a PDF.")

  defp intro(seller), do: gettext("%{seller} sent you a pro forma invoice. The PDF is attached.", seller: seller)

  defp reply(nil), do: gettext("Reply to this email to write to the seller.")
  defp reply(seller), do: gettext("Reply to this email to write to %{seller}.", seller: seller)

  defp preheader(document, lang) do
    gettext("%{amount} to pay by %{date}.",
      amount: amount(document, lang),
      date: format_date(document.due_date)
    )
  end

  defp payment_rows(document, lang) do
    [
      {pgettext("sales invoice settlement", "Amount due"), amount(document, lang)},
      {gettext("Payment due date"), format_date(document.due_date)},
      {gettext("Buyer"), document.buyer_display_name_label}
    ]
  end

  defp transfer_rows(nil), do: []

  defp transfer_rows(transfer) do
    Enum.reject(
      [
        {gettext("Recipient"), transfer.recipient},
        {gettext("Account number"), transfer.account},
        {"SWIFT", transfer.swift},
        {gettext("Transfer title"), transfer.title}
      ],
      fn {_label, value} -> value in [nil, ""] end
    )
  end

  defp amount(document, lang), do: Money.to_string!(document.effective_amount_due, locale: lang)

  defp format_date(date), do: Firmowid.Cldr.Date.to_string!(date, format: :long)
end
