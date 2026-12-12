defmodule Firmowid.Invoicing.StripeEmails do
  @moduledoc """
  The e-mail to a company's admins about what the Stripe integration left to them: payments
  without an invoice and refunds without a correction (see
  `Firmowid.Invoicing.StripeConnection.Changes.NotifyProblems`). Each row says which payment it
  is, how much and why; the Stripe settings page and the inbox list the same.
  """

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: FirmowidWeb.Core.Endpoint,
    router: FirmowidWeb.Core.Router

  import Firmowid.Mailer.Components
  import Swoosh.Email

  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Invoicing.StripeRefund
  alias Firmowid.Mailer

  @timezone "Europe/Warsaw"

  @doc "Tells the admins which Stripe payments and refunds they invoice or correct by hand."
  @spec deliver_problems([User.t()], Organization.t(), [StripePayment.t()], [StripeRefund.t()]) ::
          {:ok, Swoosh.Email.t()} | {:error, term()}
  def deliver_problems(admins, organization, payments, refunds) do
    rows =
      (Enum.map(payments, &{&1.paid_at, payment_row(&1)}) ++
         Enum.map(refunds, &{&1.refunded_at, refund_row(&1)}))
      |> Enum.sort_by(&elem(&1, 0), DateTime)
      |> Enum.map(&elem(&1, 1))

    assigns = %{
      company: organization.display_name,
      rows: rows,
      url: url(~p"/ustawienia/integracje/stripe")
    }

    email =
      new()
      |> to(Enum.map(admins, &to_string(&1.email)))
      |> Mailer.from_notifications()
      |> subject("#{assigns.company}: Stripe — #{count(length(rows))} do załatwienia ręcznie")
      |> html_body(html(assigns))
      |> text_body(text(assigns))

    with {:ok, _metadata} <- Mailer.deliver(email) do
      {:ok, email}
    end
  end

  defp payment_row(payment) do
    {"#{local_time(payment.paid_at)} · #{amount(payment.currency, payment.amount)} · #{payment.payment_intent_id}",
     payment_reason(payment.status)}
  end

  defp refund_row(refund) do
    {"#{local_time(refund.refunded_at)} · zwrot #{amount(refund.currency, refund.amount)} · #{buyer(refund.stripe_payment)}",
     refund_reason(refund)}
  end

  defp payment_reason(:untaxed), do: "Stripe nie naliczył VAT. Ustaw podatek w Stripe i wystaw fakturę ręcznie."

  defp payment_reason(:failed), do: "Nie udało się wystawić faktury. Wystaw ją ręcznie."

  defp refund_reason(%{status: :failed}), do: "Nie udało się wystawić korekty. Skoryguj fakturę ręcznie."

  defp refund_reason(%{manual_reason: :no_invoice}),
    do: "Firmowid nie wystawił faktury tej płatności. Skoryguj ją ręcznie."

  defp refund_reason(%{manual_reason: :no_credit_note}),
    do: "Bez noty kredytowej Stripe nie podaje, których pozycji dotyczy zwrot. Skoryguj fakturę ręcznie."

  defp refund_reason(%{manual_reason: :credit_note_lines}),
    do: "Nota kredytowa ma pozycje, których nie ma na fakturze. Skoryguj fakturę ręcznie."

  defp refund_reason(%{manual_reason: :advance_invoice}),
    do: "Firmowid nie koryguje faktur zaliczkowych. Skoryguj fakturę ręcznie."

  defp buyer(%{sales_invoice: %{buyer_display_name: name}}) when is_binary(name), do: name
  defp buyer(payment), do: payment.payment_intent_id

  defp local_time(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> Calendar.strftime("%d.%m, %H:%M")

  defp amount(currency, amount), do: currency |> Money.new(amount) |> Money.to_string!(locale: "pl")

  defp count(1), do: "1 sprawa"
  defp count(count) when rem(count, 100) in 12..14, do: "#{count} spraw"
  defp count(count) when rem(count, 10) in 2..4, do: "#{count} sprawy"
  defp count(count), do: "#{count} spraw"

  defp html(assigns) do
    to_html(~H"""
    <.email preheader="Te faktury i korekty Firmowid zostawił Tobie.">
      <:headline>Stripe: {count(length(@rows))} do załatwienia ręcznie</:headline>
      <:lead>Tych płatności i zwrotów Firmowid nie zafakturował sam.</:lead>
      <.detail_row :for={{label, value} <- @rows} label={label} value={value} />
      <div style="height:24px; line-height:24px; font-size:0;">&nbsp;</div>
      <.paragraph>Lista jest też na stronie integracji Stripe i w skrzynce.</.paragraph>
      <.button href={@url}>Otwórz integrację Stripe</.button>
      <:footer>
        <.fallback_link href={@url} />
      </:footer>
    </.email>
    """)
  end

  defp text(assigns) do
    """
    Stripe: #{count(length(assigns.rows))} do załatwienia ręcznie w #{assigns.company}.

    #{Enum.map_join(assigns.rows, "\n\n", fn {label, value} -> "#{label}\n#{value}" end)}

    Lista jest też na stronie integracji Stripe i w skrzynce.
    #{assigns.url}
    """
  end
end
