defmodule FirmowidWeb.Admin.Views.News do
  @moduledoc """
  The issues of the monthly news email (`Firmowid.Guidance.News`) for a superuser: how each one
  looks in every language, how many people it reaches, and the approval without which it never
  goes out. An approval covers the issue as shown; after a change it is asked for again.
  """

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Badge
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Guidance
  alias Firmowid.Guidance.News
  alias Firmowid.LocalDate
  alias FirmowidWeb.Admin.Components.AdminTabs
  alias FirmowidWeb.Infrastructure.Plugs.Locale

  @locales [:pl, :en, :uk]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: pgettext("superadmin tabs", "News emails"), locale: :pl)
     |> load_issues()}
  end

  @impl true
  def handle_event("preview", %{"locale" => locale}, socket) do
    locale = Enum.find(@locales, :pl, &(Atom.to_string(&1) == locale))
    {:noreply, socket |> assign(:locale, locale) |> load_issues()}
  end

  # The fingerprint comes from the page, so an issue that a deploy changed since is not approved unseen.
  def handle_event("approve", %{"issue" => key, "fingerprint" => fingerprint}, socket) do
    Guidance.approve_news!(%{issue: key, fingerprint: fingerprint},
      actor: socket.assigns.current_user
    )

    {:noreply, load_issues(socket)}
  end

  def handle_event("withdraw", %{"issue" => key}, socket) do
    actor = socket.assigns.current_user

    for approval <- Guidance.list_news_approvals!(actor: actor, query: [filter: [issue: key]]),
        do: Guidance.withdraw_news_approval!(approval, actor: actor)

    {:noreply, load_issues(socket)}
  end

  defp load_issues(%{assigns: %{current_user: actor, locale: locale}} = socket) do
    issues = Enum.sort_by(News.issues(), & &1.send_on(), {:desc, Date})
    assign(socket, :rows, if(issues == [], do: [], else: build_rows(issues, actor, locale)))
  end

  defp build_rows(issues, actor, locale) do
    approvals = Guidance.list_news_approvals!(actor: actor)
    deliveries = Guidance.list_news_deliveries!(actor: actor)
    organizations = Core.list_organizations!(actor: actor, load: News.policy_load())

    members =
      Core.list_active_members_in_organizations!(Enum.map(organizations, & &1.id), actor: actor)

    for issue <- issues do
      day = Enum.max([LocalDate.today(), issue.send_on()], Date)
      recipient = %{email: to_string(actor.email), first_name: nil, locale: locale}
      email = News.Email.build(recipient, issue, News.opt_out_url(actor.id))

      %{
        key: issue.key(),
        send_on: issue.send_on(),
        post_url: issue.post_url(),
        fingerprint: News.fingerprint(issue),
        status: status(issue, approvals),
        waiting: length(News.audience(issue, organizations, members, deliveries, day)),
        sent: Enum.count(deliveries, &(&1.issue == issue.key() and &1.sent_at != nil)),
        subject: email.subject,
        html: email.html_body
      }
    end
  end

  defp status(issue, approvals) do
    cond do
      News.approved?(issue, approvals) -> :approved
      Enum.any?(approvals, &(&1.issue == issue.key())) -> :changed
      true -> :waiting
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-7xl flex-col gap-4 py-4">
      <AdminTabs.admin_tabs active={:news} />

      <p :if={@rows == []} class="text-sm text-grey-700">
        {gettext("No issue of the news email is prepared. A new one appears here after a deploy.")}
      </p>

      <section
        :for={row <- @rows}
        :key={row.key}
        id={"news-#{row.key}"}
        class="flex flex-col gap-4 rounded-sm bg-white p-4"
      >
        <div class="flex flex-wrap items-start justify-between gap-4">
          <div class="flex flex-col gap-1 text-sm text-grey-700">
            <h2 class="flex items-center gap-2 text-base font-medium text-grey-900">
              {gettext("Issue %{key}", key: row.key)}
              <.badge :if={row.status == :approved} tone="success">
                {pgettext("news email issue", "Approved")}
              </.badge>
              <.badge :if={row.status != :approved} tone="partial">
                {pgettext("news email issue", "Waiting for approval")}
              </.badge>
            </h2>
            <p :if={row.status == :changed}>
              {gettext("The issue has changed since it was approved, so it needs a new approval.")}
            </p>
            <p>
              {gettext("Goes out on working days at 10:00, starting on %{date}.",
                date: Calendar.strftime(row.send_on, "%d.%m.%Y")
              )}
            </p>
            <p>
              {gettext("Sent: %{sent}. Left to send: %{waiting}.",
                sent: row.sent,
                waiting: row.waiting
              )}
            </p>
            <p>
              <.link kind="unstyled" external={row.post_url} target="_blank" class="underline">
                {row.post_url}
              </.link>
            </p>
          </div>
          <.button
            :if={row.status != :approved}
            type="button"
            size="small"
            phx-click="approve"
            phx-value-issue={row.key}
            phx-value-fingerprint={row.fingerprint}
          >
            {gettext("Approve for sending")}
          </.button>
          <.button
            :if={row.status == :approved}
            type="button"
            variant="outline"
            size="small"
            phx-click="withdraw"
            phx-value-issue={row.key}
          >
            {gettext("Withdraw approval")}
          </.button>
        </div>

        <div class="w-fit">
          <.segment_bar id={"news-#{row.key}-language"} label={gettext("Language of the preview")}>
            <:segment
              :for={{locale, language} <- Locale.languages()}
              active={Atom.to_string(@locale) == locale}
              phx-click={JS.push("preview", value: %{locale: locale})}
            >
              {language}
            </:segment>
          </.segment_bar>
        </div>

        <p class="text-sm text-grey-700">
          {gettext("Subject: %{subject}", subject: row.subject)}
        </p>
        <iframe
          title={gettext("Preview of the email")}
          srcdoc={row.html}
          sandbox=""
          class="h-[900px] w-full rounded-sm border border-grey-200"
        />
      </section>
    </div>
    """
  end
end
