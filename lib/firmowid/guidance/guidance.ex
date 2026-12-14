defmodule Firmowid.Guidance do
  @moduledoc """
  Ash domain for the guidance emails: the emails that lead a company through Firmowid, from
  the welcome email to the ones about what else it can do.

  Each email is a module implementing `Firmowid.Guidance.Email`: when it is due, who gets
  it and which variant they get. `emails/0` lists them in the order a company gets them.
  `Firmowid.Guidance.Workers.EmailWorker` sends one email to an organization's members.

  Two things start it. The welcome email goes out an hour after the organization was
  created, queued by its creation (`send_later/3`). The others are due on a day: on working
  days at 10:00 Polish time `Firmowid.Guidance.Workers.Dispatcher` queues for each
  organization the emails due that day (`due/3`), and the worker sends the first of them
  that applies to it now; one already past its day when the email is added gets it on the
  next working day.

  Every email goes out to an organization at most once: a `Firmowid.Guidance.Delivery`
  records it, or records that the email does not apply to the organization. An organization
  gets one email a day at most, and none in the 3 days after the last one it got. Nothing
  is due on public holidays, nor on the 27th and 28th, the days reserved for the planned
  monthly email about closing the month.
  """
  use Ash.Domain

  alias Firmowid.Core.Organization
  alias Firmowid.Guidance.Delivery
  alias Firmowid.Guidance.Emails
  alias Firmowid.Guidance.Workers.EmailWorker
  alias Firmowid.LocalDate

  # The assistant email comes before the others when they are due together: it is the only
  # one with a last day, the end of the welcome period.
  @emails [Emails.Welcome, Emails.Assistant, Emails.Chatgpt, Emails.Analysis]

  # The days an organization rests after each guidance email it got.
  @rest_days 3

  # The days of the month reserved for the planned monthly email about closing the month.
  @month_close_days [27, 28]

  resources do
    resource Delivery do
      define :record_delivery, action: :record
      define :list_deliveries, action: :read
    end
  end

  @doc "The guidance emails, in the order an organization gets them."
  @spec emails() :: [module()]
  def emails, do: @emails

  @doc "The guidance email whose `key/0` is `key`, as job arguments carry it."
  @spec email!(String.t()) :: module()
  def email!(key) do
    Enum.find(@emails, &(Atom.to_string(&1.key()) == key)) ||
      raise ArgumentError, "no guidance email #{inspect(key)}"
  end

  @doc "Queues `email` for the organization, to go out in `seconds`."
  @spec send_later(Ash.UUID.t(), module(), pos_integer()) ::
          {:ok, Oban.Job.t()} | {:error, term()}
  def send_later(organization_id, email, seconds) do
    %{organization_id: organization_id, emails: [email.key()]}
    |> EmailWorker.new(schedule_in: seconds)
    |> Firmowid.Oban.insert(organization_id: organization_id)
  end

  @doc """
  Tags the message's links into Firmowid with UTM parameters naming the guidance email
  (`utm_campaign`) and its variant (`utm_content`), the same values as the
  `guidance_email_sent` event, so PostHog counts the visits each email brings. Links
  elsewhere and images stay as they are. The parameter names are PostHog's, not part of
  Firmowid's own URLs.
  """
  @spec tag_links(Swoosh.Email.t(), atom(), atom()) :: Swoosh.Email.t()
  def tag_links(%Swoosh.Email{} = message, key, variant) do
    params =
      URI.encode_query(
        utm_source: "firmowid",
        utm_medium: "email",
        utm_campaign: "guidance_#{key}",
        utm_content: variant
      )

    tag = &(&1 <> if(String.contains?(&1, "?"), do: "&", else: "?") <> params)
    base = Regex.escape(FirmowidWeb.Core.Endpoint.url())

    %{
      message
      | html_body:
          Regex.replace(~r/(href=")(#{base}[^"]*)/, message.html_body, fn _, attribute, url ->
            attribute <> tag.(url)
          end),
        text_body: Regex.replace(~r/#{base}[^\s]*/, message.text_body, tag)
    }
  end

  @doc "How many days ago, in Poland, the organization was created."
  @spec days_since_signup(
          %{required(:inserted_at) => DateTime.t(), optional(atom()) => term()},
          Date.t()
        ) ::
          integer()
  def days_since_signup(organization, today), do: Date.diff(today, LocalDate.of(organization.inserted_at))

  @doc """
  The guidance emails each of the `organizations` is due `today`, in the order of
  `emails`, as `{organization_id, emails}` pairs, given the `deliveries` recorded so far:
  the emails due by their own rule (`c:Firmowid.Guidance.Email.due?/2`) that the
  organization has no delivery of, once it rested after the last email it got. None on a
  weekend, a public holiday in Poland, or the 27th and 28th.
  """
  @spec due([Organization.t()], [Delivery.t()], Date.t(), [module()]) :: [
          {Ash.UUID.t(), [module()]}
        ]
  def due(organizations, deliveries, today, emails \\ @emails)

  def due(organizations, deliveries, today, emails) do
    if LocalDate.working_day(today) == today and today.day not in @month_close_days,
      do: due_on(organizations, deliveries, today, emails),
      else: []
  end

  defp due_on(organizations, deliveries, today, emails) do
    deliveries = Enum.group_by(deliveries, & &1.organization_id)

    dispatched =
      Enum.filter(emails, &(Code.ensure_loaded?(&1) and function_exported?(&1, :due?, 2)))

    for organization <- organizations,
        delivered = Map.get(deliveries, organization.id, []),
        rested?(delivered, today),
        due =
          Enum.filter(
            dispatched,
            &(not delivered?(delivered, &1) and &1.due?(organization, today))
          ),
        due != [] do
      {organization.id, due}
    end
  end

  defp rested?(delivered, today) do
    delivered
    |> Enum.filter(&(&1.outcome == :sent))
    |> Enum.all?(&(Date.diff(today, LocalDate.of(&1.inserted_at)) >= @rest_days))
  end

  defp delivered?(delivered, email), do: Enum.any?(delivered, &(&1.email == email.key()))
end
