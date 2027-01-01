defmodule Firmowid.Ksef.UnsentInvoiceEmail do
  @moduledoc """
  The e-mail about an invoice KSeF does not have after two hours
  (`Firmowid.Ksef.Workers.UnsentInvoiceEmailWorker` says when and to whom). It has three versions:

    * the company can finish the sending: what to correct, connect or send again;
    * Firmowid caused the failure: we work on a fix;
    * KSeF has not confirmed the invoice yet: there is nothing to do.

  Each starts with what the company can do now and blames no one, but says plainly that the
  invoice is not in KSeF. The invoice's number and buyer stand only in the body, never in the
  subject, which phones show on a locked screen.
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.Ksef.SubmissionFailure
  alias Firmowid.Mailer

  @timezone "Europe/Warsaw"
  @duplicate 440

  @typedoc """
  What the e-mail is about. `place` is where the document is now: a draft, an offline24 invoice
  with its number, a deleted correction, or on its way through KSeF. `attempt` is empty while the
  invoice waits, and `invoice_id` is the corrected invoice's for a deleted correction.
  """
  @type notice :: %{
          cause: SubmissionFailure.cause() | :waiting,
          attempt: SalesInvoiceKsefSubmission.t() | nil,
          place: :draft | :offline | :deleted | :ksef,
          number: String.t(),
          correction?: boolean(),
          corrected_number: String.t() | nil,
          buyer: String.t() | nil,
          connected?: boolean(),
          sent_at: DateTime.t(),
          invoice_id: Ash.UUID.t(),
          assistant?: boolean(),
          issuer?: boolean()
        }

  @doc """
  Sends each recipient the e-mail in their language. Resend sends one e-mail per idempotency key
  within 24 hours, so a repeated delivery reaches only those the first one did not.
  """
  @spec deliver([User.t()], Organization.t(), notice()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver(recipients, organization, notice) do
    Mailer.deliver_to_each(recipients, fn lang, address ->
      {button, button_url} = button(notice, organization.id)

      assigns = %{
        title: title(notice.cause),
        intro: intro(notice),
        rows: rows(notice),
        closing: closing(notice),
        button: button,
        button_url: button_url,
        reason: recipient_reason(notice.issuer?),
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(address)
      |> Mailer.from_notifications()
      |> subject(subject_line(notice.cause, organization.display_name))
      |> html_body(html(assigns))
      |> text_body(text(assigns))
      |> put_provider_option(:idempotency_key, "#{delivery_id(notice)}-#{fingerprint(address)}")
    end)
  end

  defp delivery_id(%{attempt: nil, cause: cause, invoice_id: id}), do: "#{cause}-invoice-#{id}"
  defp delivery_id(%{attempt: attempt}), do: "unsent-invoice-#{attempt.id}"

  # Resend takes a key of at most 256 characters, and an address alone may have 254.
  defp fingerprint(address), do: :sha256 |> :crypto.hash(address) |> Base.encode16(case: :lower)

  defp html(assigns) do
    to_html(~H"""
    <.letter title={@title} preheader={hd(@intro)} lang={@lang}>
      <.paragraph :for={paragraph <- @intro} margin_bottom={16}>{typeset(paragraph)}</.paragraph>
      <.detail_row :for={{label, value} <- @rows} label={label} value={value} />
      <.paragraph :if={@closing} margin_top={24}>{typeset(@closing)}</.paragraph>
      <.action href={@button_url}>{@button}</.action>
      <:footer>
        <.fallback_line href={@button_url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>{@reason}</.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp text(assigns) do
    [
      assigns.title,
      Enum.join(assigns.intro, "\n\n"),
      Enum.map_join(assigns.rows, "\n", fn {label, value} -> "#{label}: #{value}" end),
      assigns.closing,
      "#{assigns.button}:\n#{assigns.button_url}"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  defp subject_line(:waiting, company),
    do: gettext("%{company}: the invoice is waiting for KSeF's confirmation", company: company)

  defp subject_line(:firmowid, company),
    do: gettext("%{company}: we are working on sending the invoice to KSeF", company: company)

  defp subject_line(_cause, company), do: gettext("%{company}: finish sending the invoice to KSeF", company: company)

  defp title(:waiting), do: gettext("The invoice is waiting for KSeF's confirmation")
  defp title(:firmowid), do: gettext("We are working on sending your invoice to KSeF")
  defp title(_cause), do: gettext("Finish sending the invoice to KSeF")

  # What the company can do now, by what stopped the invoice.
  defp intro(%{cause: :waiting}) do
    [
      gettext("You do not have to do anything. We sent the invoice and check every hour whether KSeF has confirmed it.")
    ]
  end

  defp intro(%{cause: :firmowid} = notice) do
    [
      nothing_to_change() <> " " <> send_again(notice.place),
      gettext(
        "We are working on a fix so that the invoice gets through KSeF. If it does not get through again or it is urgent, reply to this email and we will help."
      )
    ]
  end

  defp intro(%{cause: :invoice, place: :offline, attempt: %{error_code: 450}}) do
    [
      gettext(
        "Reply to this email and we will help you choose the next step. The content of an invoice issued offline is fixed, so sending it again does not change the details KSeF points at."
      )
    ]
  end

  # KSeF has a document of this number, or refuses a technical correction for good.
  defp intro(%{cause: :invoice, place: :offline}) do
    [
      gettext(
        "Check in KSeF which document with this number it already has, and do not send the invoice again before that. If you need help, reply to this email."
      )
    ]
  end

  defp intro(%{cause: :connection, connected?: false, place: :ksef}) do
    [
      connect_again() <>
        " " <> gettext("We will then check the invoice ourselves, so do not send it again.")
    ]
  end

  defp intro(notice), do: [preparation(notice) <> " " <> send_again(notice.place)]

  defp preparation(%{cause: :invoice, attempt: %{error_code: @duplicate}}), do: gettext("Choose another number.")

  defp preparation(%{cause: :invoice}), do: gettext("Correct the details KSeF points at.")

  defp preparation(%{cause: :permissions}) do
    gettext(
      "Give the company's KSeF connection the permission to issue invoices and connect the company again: an administrator does it in the KSeF settings."
    )
  end

  defp preparation(%{cause: :connection, connected?: false}), do: connect_again()
  defp preparation(_notice), do: nothing_to_change()

  defp connect_again, do: gettext("Connect the company to KSeF again: an administrator does it in the KSeF settings.")

  defp nothing_to_change, do: gettext("You do not have to change anything in the invoice.")

  defp send_again(:draft), do: gettext("Open the draft and issue the invoice again.")
  defp send_again(:offline), do: gettext("Open the invoice and send it to KSeF again.")
  defp send_again(:deleted), do: gettext("Issue the correction again.")

  defp rows(notice) do
    Enum.reject(
      [
        {if(notice.correction?, do: gettext("Correction"), else: gettext("Invoice")), notice.number},
        {gettext("Corrected invoice"), notice.corrected_number},
        {gettext("Buyer"), notice.buyer},
        {sending_label(notice.place), local_time(notice.sent_at)},
        {gettext("What stopped it"), stopped_by(notice)},
        {gettext("Where it is now"), place(notice.place)}
      ],
      fn {_label, value} -> value in [nil, ""] end
    )
  end

  # A failed attempt may have ended before the invoice left Firmowid.
  defp sending_label(:ksef), do: gettext("Sent to KSeF")
  defp sending_label(_place), do: gettext("Attempt to send to KSeF")

  defp stopped_by(%{cause: :waiting}), do: nil

  defp stopped_by(%{cause: :invoice, attempt: %{error_code: @duplicate, duplicate_of_ksef_number: nil}}),
    do: gettext("KSeF already has a document with this number.")

  defp stopped_by(%{cause: :invoice, attempt: %{error_code: @duplicate, duplicate_of_ksef_number: ksef_number}}),
    do: gettext("KSeF already has a document with this number: %{ksef_number}.", ksef_number: ksef_number)

  defp stopped_by(%{cause: :invoice, attempt: %{error_code: 450} = attempt}) do
    case Enum.join(attempt.error_details, "; ") do
      "" ->
        gettext("KSeF checked the content of the invoice and found details to correct.")

      details ->
        gettext("KSeF checked the content of the invoice and points at: %{details}",
          details: details
        )
    end
  end

  defp stopped_by(%{cause: :invoice}),
    do: gettext("KSeF already has a technical correction of this invoice or accepted its first version.")

  defp stopped_by(%{cause: :permissions}),
    do: gettext("The company's KSeF connection has no permission to issue invoices.")

  defp stopped_by(%{cause: :connection}), do: gettext("The company's connection to KSeF ended.")
  defp stopped_by(%{cause: :ksef}), do: gettext("KSeF did not finish processing the invoice.")

  defp stopped_by(%{cause: :firmowid}), do: gettext("A technical reason, not the details of the invoice.")

  defp place(:draft), do: gettext("In drafts, without a number. It gets one when you issue it again.")

  defp place(:offline), do: gettext("Issued offline: it keeps its number and codes.")

  defp place(:deleted), do: gettext("The correction was removed. The invoice it corrected is valid unchanged.")

  defp place(:ksef), do: gettext("Sent to KSeF. It keeps its number.")

  defp closing(%{cause: :waiting}) do
    gettext(
      "Until KSeF confirms the invoice, it is not issued there. Do not issue it again. If KSeF does not accept it, we will write to you what to do next."
    )
  end

  # Whether KSeF has the document is what the company is to check.
  defp closing(%{cause: :invoice, place: :offline, attempt: %{error_code: code}}) when code != 450, do: nil

  defp closing(%{place: :ksef}), do: gettext("KSeF has not confirmed the invoice yet, so it is not issued there.")

  defp closing(%{place: :deleted}), do: gettext("The correction is not issued in KSeF yet.")
  defp closing(_notice), do: gettext("The invoice is not issued in KSeF yet.")

  defp button(%{cause: cause, assistant?: assistant?, invoice_id: id}, organization_id)
       when cause == :waiting or not assistant?,
       do: {gettext("Open the invoice"), url(~p"/organizacja/#{organization_id}/sprzedazowe/#{id}")}

  defp button(%{invoice_id: id}, organization_id) do
    {gettext("Ask the assistant what to do next"),
     url(~p"/organizacja/#{organization_id}/sprzedazowe/#{id}?#{[asystent: "ksef"]}")}
  end

  defp recipient_reason(true), do: gettext("You receive this email because you issued this invoice in Firmowid.")

  defp recipient_reason(false), do: gettext("You receive this email as an organization administrator in Firmowid.")

  defp local_time(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m.%Y, %H:%M")
end
