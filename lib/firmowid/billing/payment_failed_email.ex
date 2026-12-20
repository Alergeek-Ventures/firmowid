defmodule Firmowid.Billing.PaymentFailedEmail do
  @moduledoc """
  The email to an organization's admins when Stripe could not charge a payment for its
  subscription: the plan, the amount, when Stripe tries again, and the button to Stripe's page
  of the invoice, where they pay it with any card or confirm it with their bank. Firmowid sends
  it instead of Stripe's own failed-payment and payment-confirmation emails
  (`Firmowid.Billing.Workers.PaymentFailedWorker` says when).
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.Mailer

  @typedoc """
  The unpaid invoice: the plan, the gross amount left to pay, whether the bank only waits for
  the payer's confirmation (3D Secure), the day of Stripe's next attempt, if any, and the
  address of Stripe's page where it is paid.
  """
  @type payment :: %{
          plan: PlanCatalog.offered_plan(),
          amount: Decimal.t(),
          confirmation?: boolean(),
          retry_on: Date.t() | nil,
          pay_url: String.t()
        }

  @doc "Tells each admin, in their language, that the payment failed and where to pay it."
  @spec deliver([User.t()], Organization.t(), payment()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver(admins, organization, payment) do
    Mailer.deliver_to_each(admins, fn lang, address ->
      assigns = %{
        plan: plan_name(payment.plan),
        amount: gross_pln(payment.amount),
        confirmation?: payment.confirmation?,
        retry_on: payment.retry_on && format_date(payment.retry_on),
        pay_url: payment.pay_url,
        settings_url: url(~p"/ustawienia/abonament"),
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(address)
      |> Mailer.from_notifications()
      |> subject(subject_line(organization.display_name, payment.confirmation?))
      |> html_body(html(assigns))
      |> text_body(text(assigns))
    end)
  end

  defp html(assigns) do
    assigns = Map.put(assigns, :title, title(assigns))

    to_html(~H"""
    <.letter title={@title} preheader={preheader(assigns)} lang={@lang}>
      <.paragraph margin_bottom={16}>{intro(assigns)}</.paragraph>
      <.detail_row label={gettext("Plan")} value={@plan} />
      <.detail_row label={gettext("Amount")} value={@amount} />
      <.detail_row :if={@retry_on} label={gettext("Next attempt")} value={@retry_on} />
      <.action href={@pay_url}>{button_label(assigns)}</.action>
      <.paragraph margin_top={24}>
        {next_payments()}
        <.text_link href={@settings_url}>{gettext("Subscription settings")}</.text_link>
      </.paragraph>
      <:footer>
        <.fallback_line href={@pay_url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext("You receive this email as an organization administrator in Firmowid.")}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp text(assigns) do
    retry =
      if assigns.retry_on, do: "#{gettext("Next attempt")}: #{assigns.retry_on}\n", else: ""

    """
    #{title(assigns)}

    #{intro(assigns)}

    #{gettext("Plan")}: #{assigns.plan}
    #{gettext("Amount")}: #{assigns.amount}
    #{retry}
    #{button_label(assigns)}:
    #{assigns.pay_url}

    #{next_payments()}
    #{gettext("Subscription settings")}: #{assigns.settings_url}
    """
  end

  defp subject_line(company, false), do: gettext("%{company}: the subscription payment failed", company: company)

  defp subject_line(company, true), do: gettext("%{company}: confirm the subscription payment", company: company)

  defp title(%{confirmation?: false}), do: gettext("We couldn't charge the subscription payment")
  defp title(%{confirmation?: true}), do: gettext("Your bank asks you to confirm the payment")

  defp preheader(%{confirmation?: false} = assigns),
    do: gettext("Pay %{amount} with the same card or another one.", amount: assigns.amount)

  defp preheader(%{confirmation?: true} = assigns),
    do: gettext("Confirm the payment of %{amount} for the subscription.", amount: assigns.amount)

  defp intro(%{confirmation?: false} = assigns) do
    gettext(
      "The payment for the %{plan} plan didn't go through. Pay it on the payment page, with the same card or another one.",
      plan: assigns.plan
    )
  end

  defp intro(%{confirmation?: true} = assigns) do
    gettext(
      "The payment for the %{plan} plan waits for your confirmation. Confirm it on the payment page, as you do when you pay online.",
      plan: assigns.plan
    )
  end

  defp button_label(%{confirmation?: false}), do: gettext("Pay the subscription")
  defp button_label(%{confirmation?: true}), do: gettext("Confirm the payment")

  defp next_payments do
    gettext("We charge the next payments to the card saved in the subscription. You can change it in the settings.")
  end

  defp plan_name(:mini), do: gettext("Mini")
  defp plan_name(:przedsiebiorca), do: gettext("Entrepreneur")
  defp plan_name(:firma), do: gettext("Company")

  defp format_date(date), do: Firmowid.Cldr.Date.to_string!(date, format: :long)
end
