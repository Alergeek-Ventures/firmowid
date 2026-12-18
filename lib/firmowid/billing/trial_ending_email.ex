defmodule Firmowid.Billing.TrialEndingEmail do
  @moduledoc """
  The email to an organization's admins a week before the free trial of its Stripe
  subscription ends: the plan, the day of the first payment and its amount, and where to
  change or cancel the subscription before it. Card networks require such a reminder before
  the first charge after a trial; Firmowid sends it instead of Stripe's own
  (`Firmowid.Billing.Workers.TrialEndingWorker` says when).
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.Mailer

  @typedoc "The subscription after its trial: plan, billing period, the day of the first payment and its gross amount."
  @type trial :: %{
          plan: PlanCatalog.offered_plan(),
          billing_period: PlanCatalog.billing_period(),
          amount: Decimal.t(),
          charge_on: Date.t()
        }

  @doc "Tells each admin, in their language, when the trial ends and what Stripe charges then."
  @spec deliver([User.t()], Organization.t(), trial()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver(admins, organization, trial) do
    url = url(~p"/ustawienia/abonament")

    Mailer.deliver_to_each(admins, fn lang, address ->
      assigns = %{
        plan: plan_name(trial.plan),
        date: format_date(trial.charge_on),
        period: period(trial.billing_period),
        amount: gettext("%{amount} gross", amount: money(trial.amount)),
        url: url,
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(address)
      |> Mailer.from_notifications()
      |> subject(
        gettext("%{company}: the trial of the %{plan} plan ends on %{date}",
          company: organization.display_name,
          plan: assigns.plan,
          date: assigns.date
        )
      )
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
      <.detail_row label={gettext("Billing period")} value={@period} />
      <.detail_row label={gettext("First payment")} value={@date} />
      <.detail_row label={gettext("Amount")} value={@amount} />
      <.paragraph margin_top={24}>{choices()}</.paragraph>
      <.action href={@url}>{gettext("Manage subscription")}</.action>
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
    #{title(assigns)}

    #{intro(assigns)}

    #{gettext("Plan")}: #{assigns.plan}
    #{gettext("Billing period")}: #{assigns.period}
    #{gettext("First payment")}: #{assigns.date}
    #{gettext("Amount")}: #{assigns.amount}

    #{choices()}

    #{gettext("Manage subscription")}:
    #{assigns.url}
    """
  end

  defp title(assigns), do: gettext("Your free trial ends on %{date}", date: assigns.date)

  defp preheader(assigns) do
    gettext("On %{date} the paid subscription starts. You don't need to do anything.",
      date: assigns.date
    )
  end

  defp intro(assigns) do
    gettext("From that day the %{plan} plan is paid, and we charge the first payment.",
      plan: assigns.plan
    )
  end

  defp choices do
    gettext(
      "You don't need to do anything. To change the plan or the card, or to cancel before the first payment, go to the subscription settings."
    )
  end

  defp period(:monthly), do: pgettext("billing period", "Monthly")
  defp period(:yearly), do: pgettext("billing period", "Yearly")

  defp money(amount), do: :PLN |> Money.new(amount) |> Money.to_string!(no_fraction_if_integer: true)

  defp plan_name(:mini), do: gettext("Mini")
  defp plan_name(:przedsiebiorca), do: gettext("Entrepreneur")
  defp plan_name(:firma), do: gettext("Company")

  defp format_date(date), do: Firmowid.Cldr.Date.to_string!(date, format: :long)
end
