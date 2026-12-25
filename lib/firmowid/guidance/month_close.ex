defmodule Firmowid.Guidance.MonthClose do
  @moduledoc """
  What the three guidance emails about closing the month share: the day they are due and what
  they show (`Firmowid.Core.MonthCloseEmail`).

  They go out one a month on the first working day of the month, about closing the previous
  one, from the first such day at least `@settled_days` days after the organization was
  created. All three are due that day; the first the organization has not had yet goes out, and
  the day after it comes only the next month (`Firmowid.Guidance`).

  Without KSeF the email leads to connecting it, with KSeF but without a bank account connected
  through the bank to connecting the account. With both it shows what the inbox holds for the
  company's books, without what the company put aside and without the transfers of earlier months
  that still have no invoice. Each recipient gets the items they see there: only admins, for
  example, see Stripe payments.
  """

  alias Firmowid.Finances
  alias Firmowid.Guidance
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias Firmowid.Mailer.Letter
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Books
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  # An organization created just before the first of the month closes nothing yet.
  @settled_days 7

  @doc "The day of `date`'s month the emails go out: the first working day."
  @spec day(Date.t()) :: Date.t()
  def day(date), do: date |> Date.beginning_of_month() |> LocalDate.working_day()

  @doc "Whether the emails are due `today` for the organization."
  @spec due?(Firmowid.Core.Organization.t(), Date.t()) :: boolean()
  def due?(organization, today),
    do: today == day(today) and Guidance.days_since_signup(organization, today) >= @settled_days

  @doc "What the email shows the organization now."
  @spec content(Guidance.Email.context()) :: {:ok, Firmowid.Core.MonthCloseEmail.content()}
  def content(%{scope: scope} = context) do
    today = LocalDate.today()

    cond do
      not Ksef.connected?(scope) -> {:ok, %{variant: :connect_ksef, today: today}}
      not bank_connected?(scope) -> {:ok, %{variant: :connect_bank, today: today}}
      true -> {:ok, inbox(context, today)}
    end
  end

  # The items depend on the role and carry texts, so members of one role and language share them.
  defp inbox(%{members: members, organization: organization}, today) do
    sections =
      for {_role_and_lang, [reader | _] = readers} <-
            Enum.group_by(members, &{&1.member.role, Letter.recipient_lang(&1.locale)}),
          scope = Scope.new!(reader, organization.id),
          sections = Letter.in_language(reader.locale, fn _lang -> sections(scope, today) end),
          member <- readers,
          into: %{},
          do: {to_string(member.email), sections}

    if Enum.all?(sections, fn {_email, sections} -> sections == [] end),
      do: %{variant: :nothing_waits, today: today},
      else: %{variant: :items, today: today, sections: sections}
  end

  # Items for information only ask nothing of the company.
  defp sections(scope, today) do
    {waiting, _put_aside} = scope |> Books.items(today) |> Queue.split_put_aside(scope)

    closed = Item.closing_month(today)

    waiting
    |> Enum.reject(&(&1.section == :info or missing_invoice_before?(&1, closed)))
    |> Queue.by_section()
  end

  defp missing_invoice_before?(%{id: "missing-invoice-" <> _id, paid_on: paid_on}, closed),
    do: Date.before?(paid_on, closed)

  defp missing_invoice_before?(_item, _closed), do: false

  # Only an account connected through the bank syncs the transfers the inbox compares; an
  # account added by hand does not.
  defp bank_connected?(scope) do
    [scope: scope]
    |> Finances.list_bank_accounts!()
    |> Enum.any?(&(not is_nil(&1.institution_id)))
  end
end
