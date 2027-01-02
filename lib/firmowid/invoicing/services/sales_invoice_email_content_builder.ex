defmodule Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilder do
  @moduledoc """
  Builds subject, text body, and HTML body for sales invoice emails, and the payment reminder a
  user sends on their own.

  The email goes to the seller's client, so it is written in the invoice's
  language (Polish for Polish buyers, English otherwise) rather than the UI
  locale, and it carries what the client needs to pay: the amount, the due
  date and the transfer details.
  """

  use Firmowid.Mailer.Letter

  alias Firmowid.Invoicing.SalesInvoice

  @doc """
  Builds localized email content for a sales invoice delivery type.

  The invoice must have `:effective_amount_due`, `:outstanding_amount`, `:effective_due_date`, `:is_paid_on_issue`,
  `:is_correction`, `:is_corrected` and `:third_parties` loaded, and a correction also
  `:given_correction_shares`. Without a `share_url` the email has no link.
  Without `firmowid_branding` the email leaves out the note that the invoice was
  issued in Firmowid. With `e_invoice?` it says what the attached XML file is.
  """
  @spec build(
          SalesInvoice.t(),
          :basic | :reminder | :invoice_correction,
          String.t() | nil,
          boolean(),
          boolean(),
          keyword()
        ) ::
          {String.t(), String.t(), String.t()}
  def build(invoice, delivery_type, share_url, firmowid_branding, e_invoice?, ash_opts) do
    lang = content_language(invoice)

    content =
      invoice
      |> content(delivery_type, lang, share_url, firmowid_branding, ash_opts)
      |> Map.update!(:lead, &(&1 <> e_invoice_note(e_invoice?)))

    {content.subject, text(content), html(content)}
  end

  @doc """
  The message asking the client to pay an overdue `invoice`, as plain text to paste anywhere.

  The invoice needs what `build/6` does and `latest_correction: [:third_parties]` loaded.
  """
  @spec reminder_message(SalesInvoice.t(), String.t()) :: String.t()
  def reminder_message(invoice, share_url) do
    lang = content_language(invoice)
    labels = labels(lang)

    content =
      invoice
      |> content(:reminder, lang, share_url, false, [])
      |> put_latest_transfer(invoice, invoice.latest_correction)

    {greeting, request, already_paid, regards} = reminder_phrases(lang, content)

    [
      greeting,
      request,
      rows_text([{labels.amount, content.amount} | transfer_rows(content, labels)]),
      content.paid_note,
      "#{labels.button}: #{share_url}",
      already_paid,
      String.trim("#{regards}\n#{invoice.seller_display_name}")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  defp reminder_phrases(:pl, content) do
    {"Dzień dobry,", "przypominamy o płatności za fakturę #{content.invoice_number}. Termin minął #{content.due_date}.",
     "Jeśli płatność została już wysłana, prosimy pominąć tę wiadomość.", "Pozdrawiamy"}
  end

  defp reminder_phrases(:en, content) do
    {"Hello,", "This is a reminder to pay invoice #{content.invoice_number}. It was due on #{content.due_date}.",
     "If you have already sent the payment, please ignore this message.", "Kind regards"}
  end

  # The client pays the invoice to the account of the latest document. An imported correction may
  # state none, which leaves the invoice's, unless a factor collects the payment now.
  defp put_latest_transfer(content, invoice, %SalesInvoice{} = correction) do
    case transfer(correction, invoice.seller_display_name, content.lang) do
      nil -> if paid_to_factor?(correction), do: %{content | transfer: nil}, else: content
      transfer -> %{content | transfer: %{transfer | title: SalesInvoice.transfer_title(invoice)}}
    end
  end

  defp put_latest_transfer(content, _invoice, _no_correction), do: content

  defp content(invoice, delivery_type, lang, share_url, firmowid_branding, ash_opts) do
    seller = invoice.seller_display_name
    number = invoice.invoice_number

    # A correcting invoice's amount is the corrected total, not what is left to
    # pay, so emails about one (correction notices and their payment reminders)
    # leave amounts to the PDF. A document that asks for no payment has no due
    # date or transfer details either.
    asks_payment? = asks_payment?(invoice)

    amount_due = amount_due(invoice, delivery_type)

    %{
      lang: lang,
      subject: subject(delivery_type, lang, number, invoice, ash_opts),
      headline: headline(delivery_type, lang, seller, number),
      lead: lead(delivery_type, lang, seller, number, invoice.buyer_display_name),
      amount: amount_due && Money.to_string!(amount_due, locale: lang),
      paid_note: paid_note(invoice, amount_due, lang),
      due_date: if(asks_payment?, do: format_date(invoice.effective_due_date, lang)),
      transfer: if(asks_payment?, do: transfer(invoice, seller, lang)),
      invoice_number: number,
      share_url: if(share_url in [nil, ""], do: nil, else: share_url),
      signup_url: url(~p"/zarejestruj"),
      firmowid_branding: firmowid_branding
    }
  end

  # Nothing is to be paid for an invoice paid on issue, a collective correction, which its
  # invoices settle, and a correction standing on its own that owes the buyer.
  defp asks_payment?(%{is_paid_on_issue: true}), do: false
  defp asks_payment?(%{given_correction_shares: [_ | _]}), do: false

  defp asks_payment?(invoice),
    do: not (SalesInvoice.standalone_correction?(invoice) and Money.negative?(invoice.effective_amount_due))

  # A reminder asks for what is left to pay; the other e-mails ask for the whole amount.
  defp amount_due(%{is_paid_on_issue: true}, _delivery_type), do: nil
  defp amount_due(%{is_correction: true}, _delivery_type), do: nil
  defp amount_due(invoice, :reminder), do: invoice.outstanding_amount
  defp amount_due(invoice, _delivery_type), do: invoice.effective_amount_due

  # Says what already came, when a reminder asks only for the rest.
  defp paid_note(_invoice, nil, _lang), do: nil

  defp paid_note(invoice, amount_due, lang) do
    if !Money.equal?(amount_due, invoice.effective_amount_due) do
      [received, total, left] =
        Enum.map(
          [
            Money.sub!(invoice.effective_amount_due, amount_due),
            invoice.effective_amount_due,
            amount_due
          ],
          &Money.to_string!(&1, locale: lang)
        )

      case lang do
        :pl -> "Otrzymaliśmy #{received} z #{total}. Do zapłaty zostało #{left}."
        :en -> "We have received #{received} of #{total}. #{left} is left to pay."
      end
    end
  end

  defp subject(:basic, :pl, number, _invoice, _opts), do: "Faktura #{number}"
  defp subject(:basic, :en, number, _invoice, _opts), do: "Invoice #{number}"

  defp subject(:reminder, :pl, number, _invoice, _opts), do: "Przypomnienie o płatności: #{number}"

  defp subject(:reminder, :en, number, _invoice, _opts), do: "Payment Reminder: #{number}"

  defp subject(:invoice_correction, lang, _number, invoice, ash_opts) do
    case {lang, previous_invoice_number(invoice, ash_opts)} do
      {:pl, nil} -> "Korekta faktury"
      {:pl, previous} -> "Korekta faktury #{previous}"
      {:en, nil} -> "Invoice Correction"
      {:en, previous} -> "Invoice Correction: #{previous}"
    end
  end

  defp previous_invoice_number(invoice, ash_opts) do
    case Ash.load!(invoice, :reference_invoice, ash_opts).reference_invoice do
      %{invoice_number: number} when is_binary(number) -> number
      _previous -> nil
    end
  end

  defp headline(:basic, :pl, nil, number), do: "Faktura #{number}"
  defp headline(:basic, :pl, seller, _number), do: "Faktura od #{seller}"
  defp headline(:basic, :en, nil, number), do: "Invoice #{number}"
  defp headline(:basic, :en, seller, _number), do: "Invoice from #{seller}"

  defp headline(:reminder, :pl, _seller, number), do: "Przypomnienie o płatności za fakturę #{number}"

  defp headline(:reminder, :en, _seller, number), do: "Payment reminder for invoice #{number}"
  defp headline(:invoice_correction, :pl, _seller, number), do: "Faktura korygująca #{number}"
  defp headline(:invoice_correction, :en, _seller, number), do: "Correcting invoice #{number}"

  defp lead(:basic, :pl, _seller, _number, nil), do: "PDF jest w załączniku."

  defp lead(:basic, :pl, _seller, _number, buyer), do: "Wystawiona dla #{full_stop(buyer)} PDF jest w załączniku."

  defp lead(:basic, :en, _seller, _number, nil), do: "The PDF is attached."

  defp lead(:basic, :en, _seller, _number, buyer), do: "Issued to #{full_stop(buyer)} The PDF is attached."

  defp lead(_type, :pl, nil, _number, _buyer), do: "PDF jest w załączniku."

  defp lead(_type, :pl, seller, _number, _buyer), do: "Od #{full_stop(seller)} PDF jest w załączniku."

  defp lead(_type, :en, nil, _number, _buyer), do: "The PDF is attached."

  defp lead(_type, :en, seller, _number, _buyer), do: "From #{full_stop(seller)} The PDF is attached."

  # A name such as "Acme sp. z o.o." already ends the sentence.
  defp full_stop(name), do: String.trim_trailing(name, ".") <> "."

  # Only companies abroad get the file, so the note is in English.
  defp e_invoice_note(true),
    do: " The XML file is the same invoice in the European e-invoice format (EN 16931), for your accounting software."

  defp e_invoice_note(false), do: ""

  @doc """
  The details a client pays `invoice` by transfer with, or nil when it is not paid so. Loaded
  `:third_parties` and `:is_corrected` are required. In English the account is a full IBAN.
  """
  @spec transfer(SalesInvoice.t(), String.t() | nil, :pl | :en) :: map() | nil
  def transfer(%{payment_method: :transfer, seller_account_number: account} = invoice, seller, lang)
      when is_binary(account) and account != "" do
    # An imported invoice whose factor collects the payment (RachunekBankowyFaktora), which its
    # correction repeats: the e-mail names no account rather than the seller's.
    if paid_to_factor?(invoice) do
      nil
    else
      %{
        recipient: seller,
        account: if(lang == :en, do: iban(account), else: account),
        swift: invoice.seller_account_swift,
        bank_name: invoice.seller_account_bank_name,
        description: invoice.seller_account_description,
        title: SalesInvoice.transfer_title(invoice)
      }
    end
  end

  def transfer(_invoice, _seller, _lang), do: nil

  defp paid_to_factor?(invoice),
    do: Enum.any?(invoice.third_parties, &(&1.role == :factor and is_binary(&1.account_number)))

  # A transfer from abroad needs the full IBAN. Polish account numbers are often
  # stored as the bare 26-digit NRB, so the country code is added and the
  # number is grouped the way IBANs are printed.
  defp iban(account) do
    compact = String.replace(account, ~r/[^[:alnum:]]/, "")

    iban =
      if String.match?(compact, ~r/^\d{26}$/), do: "PL" <> compact, else: String.upcase(compact)

    iban
    |> String.graphemes()
    |> Enum.chunk_every(4)
    |> Enum.map_join(" ", &Enum.join/1)
  end

  defp labels(:pl) do
    %{
      amount: "Do zapłaty",
      due_date: "Termin płatności",
      button: "Zobacz fakturę",
      transfer: "Dane do przelewu",
      recipient: "Odbiorca",
      account: "Numer konta",
      bank_name: "Bank",
      account_description: "Opis rachunku",
      title: "Tytuł przelewu"
    }
  end

  defp labels(:en) do
    %{
      amount: "Amount due",
      due_date: "Due date",
      button: "View invoice",
      transfer: "Bank transfer details",
      recipient: "Recipient",
      account: "IBAN",
      bank_name: "Bank",
      account_description: "Account description",
      title: "Transfer title"
    }
  end

  defp payment_rows(content, labels), do: filled([{labels.amount, content.amount}, {labels.due_date, content.due_date}])

  defp transfer_rows(%{transfer: nil}, _labels), do: []

  defp transfer_rows(%{transfer: transfer}, labels) do
    filled([
      {labels.recipient, transfer.recipient},
      {labels.account, transfer.account},
      {"SWIFT", transfer.swift},
      {labels.bank_name, transfer.bank_name},
      {labels.account_description, transfer.description},
      {labels.title, transfer.title}
    ])
  end

  defp filled(rows), do: Enum.reject(rows, fn {_label, value} -> value in [nil, ""] end)

  defp html(content) do
    labels = labels(content.lang)

    assigns = %{
      content: content,
      lang: Atom.to_string(content.lang),
      labels: labels,
      payment: payment_rows(content, labels),
      transfer: transfer_rows(content, labels)
    }

    to_html(~H"""
    <.letter title={@content.headline} preheader={preheader(@content)} lang={@lang}>
      <.paragraph margin_bottom={16}>{@content.lead}</.paragraph>
      <.detail_row :for={{label, value} <- @payment} label={label} value={value} />
      <.paragraph :if={@content.paid_note} margin_bottom={16}>{@content.paid_note}</.paragraph>
      <%= if @transfer != [] do %>
        <.heading margin="32px 0 8px">{@labels.transfer}</.heading>
        <.detail_row :for={{label, value} <- @transfer} label={label} value={value} />
      <% end %>
      <.action :if={@content.share_url} href={@content.share_url}>{@labels.button}</.action>
      <:footer>
        <.fallback_line :if={@content.share_url} href={@content.share_url} lang={@lang} />
        <.footer_line :if={@content.lang == :pl and @content.firmowid_branding} margin_bottom={0}>
          Fakturę wystawiono w Firmowidzie. Faktury z KSeF wystawisz w nim za darmo.
          <.footer_link href={@content.signup_url}>Załóż konto</.footer_link>
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp preheader(%{due_date: nil} = content), do: content.lead

  defp preheader(%{lang: :pl, amount: nil, due_date: due_date}), do: "Termin płatności #{due_date}."

  defp preheader(%{lang: :pl} = content), do: "#{content.amount}, termin płatności #{content.due_date}."

  defp preheader(%{lang: :en, amount: nil, due_date: due_date}), do: "Due date #{due_date}."
  defp preheader(%{lang: :en} = content), do: "#{content.amount}, due #{content.due_date}."

  defp text(content) do
    labels = labels(content.lang)

    [
      "#{content.headline}\n#{content.lead}",
      rows_text(payment_rows(content, labels)),
      content.paid_note,
      transfer_text(transfer_rows(content, labels), labels),
      content.share_url && "#{labels.button}: #{content.share_url}"
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  defp transfer_text([], _labels), do: nil
  defp transfer_text(rows, labels), do: "#{labels.transfer}\n#{rows_text(rows)}"

  defp rows_text(rows), do: Enum.map_join(rows, "\n", fn {label, value} -> "#{label}: #{value}" end)

  defp format_date(nil, _lang), do: nil

  defp format_date(date, lang), do: Firmowid.Cldr.Date.to_string!(date, format: :long, locale: lang)

  @doc "The language of the e-mails about `invoice`: Polish for a buyer in Poland, otherwise English."
  @spec content_language(SalesInvoice.t()) :: :pl | :en
  def content_language(%{buyer_country: "PL"}), do: :pl
  def content_language(_invoice), do: :en
end
