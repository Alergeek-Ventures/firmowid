defmodule Firmowid.Invoicing.StripeEmails do
  @moduledoc """
  The e-mail to a company's admins about what the Stripe integration left to them: payments
  without an invoice and refunds without a correction (see
  `Firmowid.Invoicing.StripeConnection.Changes.NotifyProblems`). Each row says which payment it
  is, how much and why; the Stripe settings page and the inbox list the same.
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Invoicing.StripeRefund
  alias Firmowid.Mailer

  @timezone "Europe/Warsaw"

  @doc "Tells the admins which Stripe payments and refunds they invoice or correct by hand."
  @spec deliver_problems([User.t()], Organization.t(), [StripePayment.t()], [StripeRefund.t()]) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_problems(admins, organization, payments, refunds) do
    sorted =
      (Enum.map(payments, &{&1.paid_at, {:payment, &1}}) ++
         Enum.map(refunds, &{&1.refunded_at, {:refund, &1}}))
      |> Enum.sort_by(&elem(&1, 0), DateTime)
      |> Enum.map(&elem(&1, 1))

    company = organization.display_name
    url = url(~p"/ustawienia/integracje/stripe")

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      assigns = %{
        company: company,
        rows: Enum.map(sorted, &row/1),
        url: url,
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(subject_line(company, length(assigns.rows)))
      |> html_body(html(assigns))
      |> text_body(text(assigns))
    end)
  end

  defp subject_line(company, count) do
    ngettext(
      "%{company}: Stripe — %{count} item to handle by hand",
      "%{company}: Stripe — %{count} items to handle by hand",
      count,
      company: company
    )
  end

  defp headline(count) do
    ngettext(
      "Stripe: %{count} item to handle by hand",
      "Stripe: %{count} items to handle by hand",
      count
    )
  end

  defp row({:payment, payment}) do
    {label([
       local_time(payment.paid_at),
       amount(payment.currency, payment.amount),
       payment.payment_intent_id
     ]), payment_reason(payment.status)}
  end

  defp row({:refund, refund}) do
    refund_amount = gettext("refund %{amount}", amount: amount(refund.currency, refund.amount))

    {label([local_time(refund.refunded_at), refund_amount, buyer(refund.stripe_payment)]), refund_reason(refund)}
  end

  # The row label is a narrow column: the time and the amount ("refund 99,00 zł") do not
  # split, and no line starts with "·". The last part, a payment id or a buyer's name, may
  # wrap, so a long name still fits.
  defp label(parts) do
    {glued, [last]} = Enum.split(parts, -1)
    Enum.map_join(glued, "", &(String.replace(&1, " ", "\u00A0") <> "\u00A0· ")) <> last
  end

  defp payment_reason(:untaxed),
    do: gettext("Stripe did not charge VAT. Set the tax in Stripe and issue the invoice by hand.")

  defp payment_reason(:failed), do: gettext("The invoice could not be issued. Issue it by hand.")

  defp refund_reason(%{status: :failed}), do: gettext("The correction could not be issued. Correct the invoice by hand.")

  defp refund_reason(%{manual_reason: :no_invoice}),
    do: gettext("Firmowid did not issue the invoice for this payment. Correct the invoice by hand.")

  defp refund_reason(%{manual_reason: :no_credit_note}),
    do: gettext("Without a credit note, Stripe does not say which lines the refund covers. Correct the invoice by hand.")

  defp refund_reason(%{manual_reason: :credit_note_lines}),
    do: gettext("The credit note has lines that are not on the invoice. Correct the invoice by hand.")

  defp refund_reason(%{manual_reason: :advance_invoice}),
    do: gettext("Firmowid does not correct advance invoices. Correct the invoice by hand.")

  defp buyer(%{sales_invoice: %{buyer_display_name: name}}) when is_binary(name), do: name
  defp buyer(payment), do: payment.payment_intent_id

  defp local_time(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m, %H:%M")

  defp amount(currency, amount), do: currency |> Money.new(amount) |> Money.to_string!()

  defp html(assigns) do
    assigns = Map.put(assigns, :title, headline(length(assigns.rows)))

    to_html(~H"""
    <.letter
      title={@title}
      preheader={gettext("Firmowid left these invoices and corrections for you to handle.")}
      lang={@lang}
    >
      <.paragraph margin_bottom={16}>
        {gettext("Firmowid could not handle these payments and refunds automatically.")}
      </.paragraph>
      <.detail_row :for={{label, value} <- @rows} label={label} value={value} />
      <.paragraph margin_top={24}>
        {gettext("The list is also on the Stripe integration page and in the Inbox in Firmowid.")}
      </.paragraph>
      <.action href={@url}>{gettext("Open the Stripe integration")}</.action>
      <:footer>
        <.fallback_line href={@url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext("You receive this email as an organization administrator in Firmowid.")}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp text(assigns) do
    """
    #{subject_line(assigns.company, length(assigns.rows))}

    #{gettext("Firmowid could not handle these payments and refunds automatically.")}

    #{Enum.map_join(assigns.rows, "\n\n", fn {label, value} -> "#{label}\n#{value}" end)}

    #{gettext("The list is also on the Stripe integration page and in the Inbox in Firmowid.")}
    #{assigns.url}
    """
  end
end
