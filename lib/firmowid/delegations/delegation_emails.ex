defmodule Firmowid.Delegations.DelegationEmails do
  @moduledoc "Templated notification emails for delegation submissions."

  use Firmowid.Mailer.Letter
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Member
  alias Firmowid.Core.User
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Delegations.PerDiem
  alias Firmowid.Mailer

  @doc "Notifies organization administrators that a signed settlement awaits review."
  @spec deliver_submitted_settlement([User.t() | map()], Delegation.t(), Member.t() | map()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_submitted_settlement(admins, delegation, employee) do
    name = employee_name(employee)
    url = employee_delegations_url(employee, delegation.reference)
    total = settlement_total(delegation)
    balance_kind = settlement_balance_kind(total, delegation.advance_amount)

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(gettext("Business trip settlement awaiting review"))
      |> html_body(render_submitted_settlement_html(name, delegation, total, balance_kind, url, lang))
      |> text_body(render_submitted_settlement_text(name, delegation, total, balance_kind, url))
    end)
  end

  @doc "Tells the employee that their settlement was accepted or returned for corrections."
  @spec deliver_reviewed_settlement(
          Delegation.t(),
          Member.t() | map(),
          :complete | :in_progress,
          String.t() | nil
        ) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_reviewed_settlement(delegation, employee, status, reason) do
    url = url(~p"/delegacje/#{delegation.reference}")
    total = settlement_total(delegation)
    balance_kind = settlement_balance_kind(total, delegation.advance_amount)
    balance = settlement_balance(total, delegation.advance_amount)

    Mailer.deliver_in_languages([employee.user], fn lang, addresses ->
      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(reviewed_subject(status))
      |> html_body(
        render_reviewed_settlement_html(
          delegation,
          status,
          reason,
          balance_kind,
          balance,
          url,
          lang
        )
      )
      |> text_body(
        render_reviewed_settlement_text(
          delegation,
          status,
          reason,
          balance_kind,
          balance,
          url
        )
      )
    end)
  end

  @doc "Notifies organization administrators about a new business trip request."
  @spec deliver_new_delegation([User.t() | map()], Delegation.t(), Member.t() | map()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_new_delegation(admins, delegation, employee) do
    name = employee_name(employee)
    url = employee_delegations_url(employee, delegation.reference)

    Mailer.deliver_in_languages(admins, fn lang, addresses ->
      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(gettext("Business trip order awaiting approval"))
      |> html_body(render_new_delegation_html(name, delegation, url, lang))
      |> text_body(render_new_delegation_text(name, delegation, url))
    end)
  end

  @doc "Delivers a confirmation to the employee whose delegation was approved."
  @spec deliver_approved_delegation(Delegation.t(), Member.t() | map()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_approved_delegation(delegation, employee) do
    url = url(~p"/delegacje/#{delegation.reference}")

    Mailer.deliver_in_languages([employee.user], fn lang, addresses ->
      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(gettext("Business trip approved"))
      |> html_body(render_approval_html(delegation, url, lang))
      |> text_body(render_approval_text(delegation, url))
    end)
  end

  @doc "Tells the employee that an admin cancelled their delegation."
  @spec deliver_cancelled_delegation(Delegation.t(), Member.t() | map()) ::
          {:ok, [Swoosh.Email.t()]} | {:error, term()}
  def deliver_cancelled_delegation(delegation, employee) do
    Mailer.deliver_in_languages([employee.user], fn lang, addresses ->
      new()
      |> to(addresses)
      |> Mailer.from_notifications()
      |> subject(gettext("Business trip cancelled"))
      |> html_body(render_cancellation_html(delegation, lang))
      |> text_body(render_cancellation_text(delegation))
    end)
  end

  defp render_new_delegation_html(name, delegation, delegation_url, lang) do
    assigns = %{
      name: name,
      delegation: delegation,
      url: delegation_url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter
      title={gettext("Business trip order awaiting approval")}
      preheader={"#{@name}, #{date_range(@delegation)}"}
      lang={@lang}
    >
      <.detail_row label={gettext("Employee")} value={@name} />
      <.detail_row label={gettext("Trip dates")} value={date_range(@delegation)} />
      <.detail_row label={gettext("Purpose of the trip")} value={@delegation.purpose} />
      <.detail_row
        label={gettext("Estimated amount")}
        value={Money.to_string!(@delegation.expected_cost)}
      />
      <.action href={@url}>{gettext("Open the business trip in Firmowid")}</.action>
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

  defp render_new_delegation_text(name, delegation, delegation_url) do
    """
    #{gettext("Business trip order awaiting approval")}
    #{gettext("Employee")}: #{name}
    #{gettext("Trip dates")}: #{date_range(delegation)}
    #{gettext("Purpose of the trip")}: #{delegation.purpose}
    #{gettext("Estimated amount")}: #{Money.to_string!(delegation.expected_cost)}

    #{gettext("Open the business trip in Firmowid")}:
    #{delegation_url}
    """
  end

  defp render_submitted_settlement_html(name, delegation, total, balance_kind, delegation_url, lang) do
    assigns = %{
      name: name,
      delegation: delegation,
      total: total,
      balance_label: balance_label(balance_kind),
      balance: settlement_balance(total, delegation.advance_amount),
      url: delegation_url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter
      title={gettext("Business trip settlement awaiting review")}
      preheader={"#{@name}, #{date_range(@delegation)}"}
      lang={@lang}
    >
      <.paragraph margin_bottom={16}>
        {typeset(
          gettext("The signed business trip settlement and the proof of expenses are in Firmowid.")
        )}
      </.paragraph>
      <.detail_row label={gettext("Employee")} value={@name} />
      <.detail_row label={gettext("Trip dates")} value={date_range(@delegation)} />
      <.detail_row label={gettext("Purpose of the trip")} value={@delegation.purpose} />
      <.detail_row label={gettext("Total costs")} value={Money.to_string!(@total)} />
      <.detail_row label={@balance_label} value={Money.to_string!(@balance)} />
      <.action href={@url}>{gettext("Open the settlement in Firmowid")}</.action>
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

  defp render_submitted_settlement_text(name, delegation, total, balance_kind, delegation_url) do
    """
    #{gettext("Business trip settlement awaiting review")}
    #{gettext("The signed business trip settlement and the proof of expenses are in Firmowid.")}
    #{gettext("Employee")}: #{name}
    #{gettext("Trip dates")}: #{date_range(delegation)}
    #{gettext("Purpose of the trip")}: #{delegation.purpose}
    #{gettext("Total costs")}: #{Money.to_string!(total)}
    #{balance_label(balance_kind)}: #{Money.to_string!(settlement_balance(total, delegation.advance_amount))}

    #{gettext("Open the settlement in Firmowid")}:
    #{delegation_url}
    """
  end

  defp reviewed_subject(:complete), do: gettext("Business trip settlement approved")
  defp reviewed_subject(:in_progress), do: gettext("Business trip settlement needs corrections")

  defp reviewed_lead(:complete), do: gettext("Your employer approved your business trip settlement.")

  defp reviewed_lead(:in_progress), do: gettext("Your employer returned your business trip settlement for correction.")

  defp render_reviewed_settlement_html(delegation, status, reason, balance_kind, balance, delegation_url, lang) do
    assigns = %{
      delegation: delegation,
      status: status,
      reason: reason || "",
      balance_label: employee_balance_label(balance_kind),
      balance: balance,
      url: delegation_url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter title={reviewed_subject(@status)} preheader={date_range(@delegation)} lang={@lang}>
      <.paragraph margin_bottom={16}>{typeset(reviewed_lead(@status))}</.paragraph>
      <.detail_row label={gettext("Trip dates")} value={date_range(@delegation)} />
      <.detail_row label={gettext("Purpose of the trip")} value={@delegation.purpose} />
      <.detail_row
        :if={@status == :complete}
        label={@balance_label}
        value={Money.to_string!(@balance)}
      />
      <.quotation
        :if={@status == :in_progress}
        label={pgettext("business trip settlement", "Remarks")}
      >
        {@reason}
      </.quotation>
      <.action href={@url}>{gettext("Open the settlement in Firmowid")}</.action>
      <:footer>
        <.fallback_line href={@url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext("You receive this email because you use business trips in Firmowid.")}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp render_reviewed_settlement_text(delegation, status, reason, balance_kind, balance, delegation_url) do
    remarks =
      if status == :in_progress do
        "#{pgettext("business trip settlement", "Remarks")}: #{reason}\n"
      else
        ""
      end

    balance_line =
      if status == :complete do
        "#{employee_balance_label(balance_kind)}: #{Money.to_string!(balance)}\n"
      else
        ""
      end

    """
    #{reviewed_subject(status)}
    #{reviewed_lead(status)}
    #{gettext("Trip dates")}: #{date_range(delegation)}
    #{gettext("Purpose of the trip")}: #{delegation.purpose}
    #{balance_line}#{remarks}
    #{gettext("Open the settlement in Firmowid")}:
    #{delegation_url}
    """
  end

  defp render_approval_html(delegation, delegation_url, lang) do
    assigns = %{
      delegation: delegation,
      url: delegation_url,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter
      title={gettext("Business trip approved")}
      preheader={date_range(@delegation)}
      lang={@lang}
    >
      <.paragraph margin_bottom={16}>
        {typeset(gettext("Your employer approved your business trip. You're good to go."))}
      </.paragraph>
      <.detail_row label={gettext("Trip dates")} value={date_range(@delegation)} />
      <.detail_row label={gettext("Purpose of the trip")} value={@delegation.purpose} />
      <.detail_row
        label={gettext("Estimated amount")}
        value={Money.to_string!(@delegation.expected_cost)}
      />
      <.action href={@url}>{gettext("Open the business trip in Firmowid")}</.action>
      <:footer>
        <.fallback_line href={@url} lang={@lang} />
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext("You receive this email because you use business trips in Firmowid.")}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp render_approval_text(delegation, delegation_url) do
    """
    #{gettext("Business trip approved")}
    #{gettext("Your employer approved your business trip. You're good to go.")}
    #{gettext("Trip dates")}: #{date_range(delegation)}
    #{gettext("Purpose of the trip")}: #{delegation.purpose}
    #{gettext("Estimated amount")}: #{Money.to_string!(delegation.expected_cost)}

    #{gettext("Open the business trip in Firmowid")}:
    #{delegation_url}
    """
  end

  # No button: the business trip page does not show a cancelled trip.
  defp render_cancellation_html(delegation, lang) do
    assigns = %{
      delegation: delegation,
      lang: lang,
      home_url: url(~p"/"),
      help_url: url(~p"/pomoc")
    }

    to_html(~H"""
    <.letter
      title={gettext("Business trip cancelled")}
      preheader={date_range(@delegation)}
      lang={@lang}
    >
      <.paragraph margin_bottom={16}>
        {typeset(gettext("Your employer cancelled your business trip."))}
      </.paragraph>
      <.detail_row label={gettext("Trip dates")} value={date_range(@delegation)} />
      <.detail_row label={gettext("Purpose of the trip")} value={@delegation.purpose} />
      <:footer>
        <.company_line home_url={@home_url} help_url={@help_url} lang={@lang} />
        <.footer_line margin_bottom={0}>
          {gettext("You receive this email because you use business trips in Firmowid.")}
        </.footer_line>
      </:footer>
    </.letter>
    """)
  end

  defp render_cancellation_text(delegation) do
    """
    #{gettext("Business trip cancelled")}
    #{gettext("Your employer cancelled your business trip.")}
    #{gettext("Trip dates")}: #{date_range(delegation)}
    #{gettext("Purpose of the trip")}: #{delegation.purpose}
    """
  end

  defp settlement_total(delegation) do
    per_diem = PerDiem.for_delegation(delegation)
    initial = if per_diem, do: per_diem.total, else: Money.new(:PLN, 0)

    Enum.reduce(delegation.expenses, initial, fn expense, total ->
      amount = expense.settlement_amount || expense.expense_amount
      Money.add!(total, amount)
    end)
  end

  defp settlement_balance_kind(total, advance) do
    if Money.compare(total, advance) in [:gt, :eq], do: :pay, else: :refund
  end

  defp settlement_balance(total, advance) do
    if settlement_balance_kind(total, advance) == :pay,
      do: Money.sub!(total, advance),
      else: Money.sub!(advance, total)
  end

  defp balance_label(:pay), do: gettext("To be paid to the employee")
  defp balance_label(:refund), do: gettext("To be returned by the employee")

  defp employee_balance_label(:pay), do: gettext("You will receive")
  defp employee_balance_label(:refund), do: gettext("You need to return")

  defp employee_name(%{name: name}) when is_binary(name) and name != "", do: name
  defp employee_name(%{user: %{email: email}}), do: to_string(email)
  defp employee_name(%{user: nil}), do: ""

  defp employee_delegations_url(member, reference),
    do: url(~p"/zarzadzanie/pracownicy/#{member.id}/delegacje/#{reference}")

  defp date_range(%{start_date: start_date, end_date: end_date}) do
    "#{format_date(start_date)} – #{format_date(end_date)}"
  end

  defp format_date(date), do: Calendar.strftime(date, "%d.%m.%Y")
end
