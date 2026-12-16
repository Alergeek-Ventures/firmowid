defmodule Firmowid.Billing.PlanLimitEmails do
  @moduledoc """
  Emails to an organization's admins about usage above its billing plan: when it
  goes above the plan and when the plan switches the excess off (see
  `Firmowid.Billing.PlanLimits`).
  """

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Billing.PlanLimits
  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.LocalDate
  alias Firmowid.Mailer

  @doc """
  Tells the admins that the organization uses more than its plan includes and
  what happens from the decision day.
  """
  @spec deliver_limit_exceeded(
          [User.t()],
          Organization.t(),
          PlanCatalog.usage(),
          [PlanCatalog.limited()],
          Date.t()
        ) :: {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_limit_exceeded(admins, organization, usage, exceeded, decision_on) do
    limits = PlanCatalog.plan!(organization.billing_plan).limits
    company = organization.display_name
    decision_today? = Date.compare(decision_on, LocalDate.today()) != :gt
    switch_off_on = Date.add(decision_on, PlanLimits.decision_days())
    url = url(~p"/limit-planu")

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      assigns = %{
        plan: plan_name(organization.billing_plan),
        rows:
          Enum.map(exceeded, fn limited ->
            {label(limited),
             gettext("%{usage}, the plan includes %{limit}",
               usage: usage[limited],
               limit: limits[limited]
             )}
          end),
        decision_today?: decision_today?,
        decision_on: format_date(decision_on),
        switch_off_on: format_date(switch_off_on),
        url: url,
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(
        gettext("%{company} uses more than the %{plan} plan includes",
          company: company,
          plan: assigns.plan
        )
      )
      |> html_body(limit_exceeded_html(assigns))
      |> text_body(limit_exceeded_text(assigns))
    end)
  end

  @doc """
  Tells the admins how many people, banks and projects the plan switched off
  and that a higher plan brings them back.
  """
  @spec deliver_excess_switched_off([User.t()], Organization.t(), %{
          PlanCatalog.limited() => non_neg_integer()
        }) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_excess_switched_off(admins, organization, switched_off) do
    company = organization.display_name
    url = url(~p"/ustawienia/abonament")

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      assigns = %{
        plan: plan_name(organization.billing_plan),
        rows:
          for(
            limited <- PlanCatalog.limited(),
            switched_off[limited] > 0,
            do: {label(limited), "#{switched_off[limited]}"}
          ),
        url: url,
        lang: lang,
        home_url: url(~p"/"),
        help_url: url(~p"/pomoc")
      }

      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(
        gettext("%{company}: we switched off what exceeds the %{plan} plan",
          company: company,
          plan: assigns.plan
        )
      )
      |> html_body(switched_off_html(assigns))
      |> text_body(switched_off_text(assigns))
    end)
  end

  defp limit_exceeded_html(assigns) do
    assigns = Map.put(assigns, :title, exceeded_title(assigns))

    to_html(~H"""
    <.letter
      title={@title}
      preheader={preheader(@decision_today?, @decision_on)}
      lang={@lang}
    >
      <.paragraph :if={!@decision_today?} margin_bottom={16}>
        {gettext("Everything works normally until %{date}.", date: @decision_on)}
      </.paragraph>
      <.paragraph :if={@decision_today?} margin_bottom={16}>
        {gettext("Everything works, but we need your decision.")}
      </.paragraph>
      <.detail_row :for={{label, value} <- @rows} label={label} value={value} />
      <.paragraph :if={!@decision_today?} margin_top={24} margin_bottom={16}>
        {gettext(
          "From %{date} you will need to choose: a higher plan or what stays switched on in the %{plan} plan.",
          date: @decision_on,
          plan: @plan
        )}
      </.paragraph>
      <.paragraph :if={@decision_today?} margin_top={24} margin_bottom={16}>
        {gettext(
          "Choose a higher plan or what stays switched on in the %{plan} plan.",
          plan: @plan
        )}
      </.paragraph>
      <.paragraph>
        {gettext(
          "If you do not choose, on %{date} we will switch off the most recently added people, banks and projects above the limit. Nothing is deleted, and a higher plan brings them back right away.",
          date: @switch_off_on
        )}
      </.paragraph>
      <.action href={@url}>
        {if @decision_today?,
          do: gettext("Choose now"),
          else: gettext("See your options")}
      </.action>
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

  defp preheader(true, _decision_on), do: gettext("Everything works, but we need your decision.")

  defp preheader(false, decision_on),
    do: gettext("Everything works normally. A choice is needed from %{date}.", date: decision_on)

  defp exceeded_title(assigns) do
    gettext("Your company uses more than the %{plan} plan includes", plan: assigns.plan)
  end

  defp limit_exceeded_text(assigns) do
    choice =
      if assigns.decision_today? do
        gettext(
          "Choose a higher plan or what stays switched on in the %{plan} plan.",
          plan: assigns.plan
        )
      else
        gettext(
          "Everything works normally until %{date}. From that day you will need to choose: a higher plan or what stays switched on in the %{plan} plan.",
          date: assigns.decision_on,
          plan: assigns.plan
        )
      end

    """
    #{exceeded_title(assigns)}

    #{Enum.map_join(assigns.rows, "\n", fn {label, value} -> "#{label}: #{value}" end)}

    #{choice}

    #{gettext("If you do not choose, on %{date} we will switch off the most recently added people, banks and projects above the limit. Nothing is deleted, and a higher plan brings them back right away.",
    date: assigns.switch_off_on)}

    #{if assigns.decision_today?,
      do: gettext("Choose now"),
      else: gettext("See your options")}:
    #{assigns.url}
    """
  end

  defp switched_off_html(assigns) do
    assigns = Map.put(assigns, :title, switched_off_title(assigns))

    to_html(~H"""
    <.letter
      title={@title}
      preheader={gettext("We did not delete anything. A higher plan will restore everything.")}
      lang={@lang}
    >
      <.paragraph margin_bottom={16}>
        {gettext(
          "No choice was made, so we switched off the most recently added people, banks and projects above the limit:"
        )}
      </.paragraph>
      <.detail_row :for={{label, value} <- @rows} label={label} value={value} />
      <.paragraph margin_top={24}>
        {gettext(
          "We did not delete anything. People and projects are in the archive, and accounts in switched-off banks kept their history but no longer sync. A higher plan will restore them right away."
        )}
      </.paragraph>
      <.action href={@url}>{gettext("See the subscription")}</.action>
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

  defp switched_off_title(assigns) do
    gettext("We switched off what exceeds the %{plan} plan", plan: assigns.plan)
  end

  defp switched_off_text(assigns) do
    """
    #{switched_off_title(assigns)}

    #{gettext("No choice was made, so we switched off the most recently added people, banks and projects above the limit:")}
    #{Enum.map_join(assigns.rows, "\n", fn {label, value} -> "#{label}: #{value}" end)}

    #{gettext("We did not delete anything. People and projects are in the archive, and accounts in switched-off banks kept their history but no longer sync. A higher plan will restore them right away.")}

    #{gettext("See the subscription")}:
    #{assigns.url}
    """
  end

  defp label(:users), do: gettext("Users")
  defp label(:bank_institutions), do: gettext("Banks")
  defp label(:active_projects), do: gettext("Projects")

  defp plan_name(:free), do: gettext("Free")
  defp plan_name(:mini), do: gettext("Mini")
  defp plan_name(:przedsiebiorca), do: gettext("Entrepreneur")
  defp plan_name(:firma), do: gettext("Company")

  defp format_date(date), do: Firmowid.Cldr.Date.to_string!(date, format: :long)
end
