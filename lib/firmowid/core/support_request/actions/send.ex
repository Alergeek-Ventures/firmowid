defmodule Firmowid.Core.SupportRequest.Actions.Send do
  @moduledoc """
  Sends a support request as a PostHog Support email ticket.

  The ticket's first email goes to the member from the support address, in their
  language, and repeats their message, so they know it arrived and can answer with
  more details or files. A private note then tells the team the context the member
  would otherwise have to be asked for.

  A team member in a customer's account (impersonation) cannot send: the ticket would
  email the customer.
  """

  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext
  use Phoenix.VerifiedRoutes, endpoint: FirmowidWeb.Core.Endpoint, router: FirmowidWeb.Core.Router

  alias Firmowid.Core
  alias Firmowid.Core.Services.PosthogSupportClient
  alias Firmowid.Core.Services.SupportAttachments
  alias Firmowid.Core.UserRole
  alias Firmowid.Finances
  alias Firmowid.Ksef
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  # What the browser reports as text, in the order the note lists it; other keys are ignored.
  @browser_fields [
    {"user_agent", "Przeglądarka"},
    {"viewport", "Okno"},
    {"screen", "Ekran"},
    {"language", "Język przeglądarki"},
    {"online", "Online"}
  ]
  @session_id ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/
  @sentry_event_id ~r/\A[0-9a-f]{32}\z/
  @browser_value_limit 500
  @max_sessions 10

  @impl true
  def run(input, _opts, %{actor: user, tenant: tenant} = context) do
    if Core.impersonator_id(user) do
      {:error, "A team member in a customer's account cannot send support requests as the customer"}
    else
      with {:ok, organization} <- Core.get_organization(tenant, Ash.Context.to_opts(context)),
           note = note(user, organization, input.arguments),
           {:ok, ticket} <- PosthogSupportClient.compose(compose_params(user, input.arguments)) do
        add_note(ticket, note)
      end
    end
  end

  # The ticket exists and the member got its email, so a missing note must not make them
  # send again: that would open a second ticket. The team reads the failure in the logs.
  defp add_note(ticket, note) do
    case PosthogSupportClient.add_note(ticket.id, note) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.error("Support ticket #{ticket.number} has no context note: #{inspect(reason)}")
    end

    {:ok, ticket.number}
  end

  defp compose_params(user, %{message: message}) do
    Gettext.with_locale(Firmowid.Gettext, to_string(user.locale || :pl), fn ->
      %{
        # PostHog finds the person by this address. A distinct id would make it refuse a member
        # whose address changed after sign-in, the last time the app told PostHog the address.
        recipient_email: to_string(user.email),
        email_subject: summary(message),
        message: confirmation(message),
        tags: ["aplikacja"]
      }
    end)
  end

  defp summary(message) do
    first_line = message |> String.trim() |> String.split("\n", parts: 2) |> hd() |> String.trim()

    if String.length(first_line) > 80,
      do: String.slice(first_line, 0, 79) <> "…",
      else: first_line
  end

  # The message goes as written: quoting each line would push a long one past PostHog's
  # 5000 characters.
  defp confirmation(message) do
    Enum.join(
      [
        gettext("We got your message and will reply to this email."),
        gettext("You can reply to it with more details, screenshots or files."),
        "---",
        message
      ],
      "\n\n"
    )
  end

  # The team reads the note in Polish.
  defp note(user, organization, %{page: page, browser: browser, attachments: attachments}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization.id, role: :support_request},
      tenant: organization.id
    }

    sections = [
      "**Zgłoszenie z aplikacji**",
      section("Kto", [
        {"Użytkownik", "#{user.id} (#{role(user)})"},
        {"Język interfejsu", user.locale || "domyślny (pl)"}
      ]),
      section("Organizacja", [
        {"Nazwa", "#{text(organization.name)} (#{organization.id})"},
        {"Plan", organization.billing_plan},
        {"Pierwsze kroki", onboarding(organization)},
        {"KSeF", ksef(organization)},
        {"Konta bankowe", bank_accounts(scope)},
        {"Panel admina", url(~p"/admin/rozliczenia/#{organization.id}")}
      ]),
      section("Gdzie", [
        {"Strona", text(page["path"])},
        {"Widok", Enum.join(Enum.reject([page["view"], page["live_action"]], &is_nil/1), " · ")},
        {"Wersja", Application.get_env(:sentry, :release) || "nieznana"}
      ]),
      section(
        "Przeglądarka",
        for({key, label} <- @browser_fields, do: {label, browser_value(browser[key])}) ++
          [
            {"Nagranie sesji", replay_urls(browser["session_id"])},
            {"Ostatni błąd w Sentry (event id)", matching(browser["sentry_event_id"], @sentry_event_id)}
          ]
      ),
      if(attachments != [],
        do:
          section(
            "Załączniki (otworzy je tylko superużytkownik)",
            Enum.map(attachments, &attachment/1)
          )
      )
    ]

    sections |> Enum.reject(&is_nil/1) |> Enum.join("\n\n")
  end

  defp section(title, rows) do
    lines = for {label, value} <- rows, value not in [nil, ""], do: "- #{label}: #{value}"
    Enum.join(["**#{title}**" | lines], "\n")
  end

  # The name is the stored one, which holds only letters, digits, dots, dashes and underscores.
  defp attachment(key) do
    {organization_id, id, filename} = SupportAttachments.parts(key)
    {filename, url(~p"/admin/zgloszenia/#{organization_id}/#{id}/#{filename}")}
  end

  defp role(%{member: %{role: role}}), do: UserRole.label(role)

  defp onboarding(%{onboarding_completed_at: nil}), do: "w trakcie"

  defp onboarding(%{onboarding_completed_at: completed_at}),
    do: "zakończone #{Date.to_iso8601(DateTime.to_date(completed_at))}"

  defp ksef(organization), do: Map.get(Ksef.connection_statuses([organization.id]), organization.id, "niepołączony")

  defp bank_accounts(scope) do
    accounts = Finances.list_bank_accounts!(scope: scope)
    connected = Enum.filter(accounts, & &1.institution_id)
    suspended = Enum.count(accounts, & &1.suspended_by_plan_at)

    banks = connected |> Enum.map(& &1.institution_name) |> Enum.uniq()

    [
      "#{length(accounts)}",
      "przez bank: #{length(connected)}" <>
        if(banks == [], do: "", else: " (#{Enum.join(banks, ", ")})"),
      if(suspended > 0, do: "wstrzymane przez plan: #{suspended}")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(", ")
  end

  # The hook sends text, numbers and booleans; any other value is dropped.
  defp browser_value(value) when is_binary(value), do: value |> String.slice(0, @browser_value_limit) |> text()

  defp browser_value(value) when is_number(value) or is_boolean(value), do: to_string(value)
  defp browser_value(_value), do: nil

  # The browser and the member choose these values, so they stay one line of literal text: a
  # line break or Markdown in them must not pass for a row of the note.
  defp text(value) do
    "`" <> (value |> String.replace("`", "'") |> String.replace(~r/\s+/u, " ")) <> "`"
  end

  # A recording the member asked for spans a new session after each full page load; the last
  # ones show the problem.
  defp replay_urls(session_ids) do
    session_ids
    |> List.wrap()
    |> Enum.filter(&(is_binary(&1) and &1 =~ @session_id))
    |> Enum.take(-@max_sessions)
    |> Enum.map_join(" ", &PosthogSupportClient.replay_url/1)
  end

  defp matching(value, pattern) do
    if is_binary(value) and value =~ pattern, do: value
  end
end
