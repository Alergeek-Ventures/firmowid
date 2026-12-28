defmodule FirmowidWeb.Auth.Components.McpConsent do
  @moduledoc """
  Firmowid-styled consent screen for MCP OAuth authorization.

  Renders a standalone HTML document that
  loads app CSS and mirrors the login page layout. The approval names the
  organization the client will work in (see
  `FirmowidWeb.Auth.Utilities.ConsentOrganization`): a choice when the account has
  several. The client's logo stands beside Firmowid's at the top.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Auth.Components.ClientLogo, only: [connection_logos: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core.Member
  alias Firmowid.Core.Organization
  alias FirmowidWeb.Auth.Components.ClientLogo
  alias FirmowidWeb.Settings.Utilities.Navigation, as: SettingsNavigation
  alias Phoenix.HTML.Safe

  @context_key {__MODULE__, :context}

  @doc """
  Stores the account's organizations, the preselected one and the client's app
  for the consent screen rendered later in this request.

  ConsentRouter renders the view with its own assigns only, without the conn.
  """
  @spec put_context([Organization.t()], Member.t() | nil, ClientLogo.app()) :: :ok
  def put_context(organizations, selected, app) do
    Process.put(@context_key, %{
      organizations: organizations,
      selected_id: selected && selected.organization_id,
      app: app
    })

    :ok
  end

  @doc "Forgets the context when the request ends without rendering the screen."
  @spec delete_context() :: :ok
  def delete_context do
    Process.delete(@context_key)
    :ok
  end

  @doc """
  Render the consent screen as HTML iodata for ConsentRouter, or, as `:unavailable`,
  the statement that the account's companies have no active plan (rendered
  by `ConsentOrganization` itself, so no code is issued), or, as `:support_access`,
  the statement that a Firmowid team member working as the account cannot connect an
  app.
  """
  @spec render(:consent | :unavailable | :support_access, map()) :: iodata()
  def render(:unavailable, assigns) do
    Safe.to_iodata(~H"""
    <.document app={@app}>
      <h1 class="text-center text-2xl font-bold text-balance text-grey-900">
        {gettext("Connecting AI clients requires an active Firmowid plan.")}
      </h1>
      <p class="mbs-3 text-center text-sm text-grey-600">
        {gettext("Company")}
        <span class="font-medium text-grey-900">{@organization.display_name}</span>
      </p>
      <p :if={!@owner?} class="mbs-7 text-center text-sm text-grey-900">
        {gettext("Ask the company owner to change the plan.")}
      </p>
      <div :if={@owner?} class="mbs-8 grid gap-3">
        <.link
          kind="button"
          variant="special"
          redirect={SettingsNavigation.canonical_path(:subscription)}
          class="w-full"
        >
          {gettext("See the subscription")}
        </.link>
      </div>
    </.document>
    """)
  end

  def render(:support_access, assigns) do
    Safe.to_iodata(~H"""
    <.document app={@app}>
      <h1 class="text-center text-2xl font-bold text-balance text-grey-900">
        {gettext("Not available while you are using the app as a customer.")}
      </h1>
    </.document>
    """)
  end

  def render(:consent, assigns) do
    context = Process.delete(@context_key) || %{organizations: [], selected_id: nil, app: :mcp}
    assigns = Map.merge(assigns, context)

    Safe.to_iodata(~H"""
    <.document app={@app}>
      <h1 class="text-center text-2xl font-bold text-balance wrap-break-word text-grey-900">
        {gettext("Connect %{client} to Firmowid?", client: @client_name)}
      </h1>
      <form method="POST" action={@action_path}>
        <input type="hidden" name="_csrf_token" value={@csrf_token} />
        <input type="hidden" name="consent_request" value={@consent_request} />
        <.company
          client_name={@client_name}
          organizations={@organizations}
          selected_id={@selected_id}
        />
        <%!-- What the MCP tools (Firmowid.AiTools.mcp/0) can do, in plain words. --%>
        <ul class="mbs-7 grid gap-3.5 text-sm text-grey-900">
          <.permission text={
            gettext(
              "Reads the company's inbox, invoices, pro formas, clients, transfers, salaries, business trips, working time, leave and who works where"
            )
          }>
            <Lucideicons.eye class="size-4.5" />
          </.permission>
          <.permission text={
            gettext(
              "Records working time, leave and where you work, adds notes and categories, corrects expected payments, matches transfers with invoices, salaries and business trips, and remembers for the whole company that a transfer does not pay an invoice"
            )
          }>
            <Lucideicons.pencil_line class="size-4.5" />
          </.permission>
          <.permission text={
            gettext(
              "Skips transfers and invoices that need no matching, such as costs paid outside the connected bank accounts"
            )
          }>
            <Lucideicons.banknote class="size-4.5" />
          </.permission>
          <.permission text={gettext("Asks the connected banks for new transfers when you want them")}>
            <Lucideicons.refresh_cw class="size-4.5" />
          </.permission>
          <.permission text={gettext("Changes your profile, including the bank account for your pay")}>
            <Lucideicons.user_round_pen class="size-4.5" />
          </.permission>
          <.permission text={gettext("Adds cost invoices from files you share in the conversation")}>
            <Lucideicons.file_up class="size-4.5" />
          </.permission>
          <.permission text={
            gettext("Saves invoice drafts, which go to KSeF only after you confirm them")
          }>
            <Lucideicons.file_check class="size-4.5" />
          </.permission>
          <.permission text={gettext("Prepares pro formas, issued only after you confirm them")}>
            <Lucideicons.file_text class="size-4.5" />
          </.permission>
          <.permission text={gettext("Reports problems with Firmowid's tools to the Firmowid team")}>
            <Lucideicons.message_square_warning class="size-4.5" />
          </.permission>
          <.permission
            text={gettext("Never gets your KSeF or bank login details")}
            class="border-bs border-grey-200 pbs-3.5"
          >
            <Lucideicons.lock class="size-4.5" />
          </.permission>
        </ul>
        <div class="mbs-8 grid gap-3">
          <.button variant="special" type="submit" name="action" value="approve" class="w-full">
            {gettext("Allow")}
          </.button>
          <.button variant="outline" type="submit" name="action" value="deny" class="w-full">
            {gettext("Deny")}
          </.button>
        </div>
      </form>
      <p class="mbs-5 text-center text-xs text-grey-600">
        {gettext("After your decision you will return to %{host}.",
          host: redirect_host(@redirect_uri)
        )}
      </p>
      <%!-- The request as the OAuth server sees it, for those who compare addresses. --%>
      <details class="mbs-2 text-center text-xs text-grey-600">
        <summary class="cursor-pointer underline underline-offset-4">
          {gettext("Technical details")}
        </summary>
        <dl class="mbs-3 grid gap-2 text-start [&_dd]:font-mono [&_dd]:break-all [&_dt]:font-medium [&_dt]:text-grey-900">
          <div>
            <dt>{gettext("Scope")}</dt>
            <dd>{@scope}</dd>
          </div>
          <div>
            <dt>{gettext("Resource")}</dt>
            <dd>{@resource}</dd>
          </div>
          <div>
            <dt>{gettext("Redirect")}</dt>
            <dd>{@redirect_uri}</dd>
          </div>
        </dl>
      </details>
    </.document>
    """)
  end

  attr :app, :atom, required: true
  slot :inner_block, required: true

  # The page every screen of the connection shares: the head, and the card with both logos.
  defp document(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html class="h-full" lang={Gettext.get_locale(Firmowid.Gettext)}>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>{gettext("MCP authorization")} · Firmowid</title>
        <link rel="icon" type="image/png" href="/images/favicon.png" />
        <link
          rel="preload"
          as="font"
          type="font/woff2"
          href="/fonts/geist-latin.woff2"
          crossorigin
        />
        <link
          rel="preload"
          as="font"
          type="font/woff2"
          href="/fonts/geist-latin-ext.woff2"
          crossorigin
        />
        <link rel="stylesheet" href="/assets/app.css" />
      </head>
      <body class="h-full">
        <div class="relative flex min-h-screen w-screen items-center justify-center overflow-clip px-4">
          <img
            src="/images/figurine.png"
            alt=""
            class="absolute -top-20 left-1/2 h-[135vh] opacity-10"
          />
          <div class="z-10 w-full max-w-md rounded-2xl bg-white p-8 ring-1 ring-grey-200">
            <.connection_logos app={@app} class="mbe-5" />
            {render_slot(@inner_block)}
          </div>
        </div>
      </body>
    </html>
    """
  end

  attr :client_name, :string, required: true
  attr :organizations, :list, required: true
  attr :selected_id, :string, required: true

  # One company is named; with several the person picks, in plain rows rather than boxes.
  defp company(%{organizations: [organization]} = assigns) do
    assigns = assign(assigns, :organization, organization)

    ~H"""
    <input type="hidden" name="organization_id" value={@organization.id} />
    <p class="mbs-3 text-center text-sm text-grey-600">
      {gettext("Company")}
      <span class="font-medium text-grey-900">{@organization.display_name}</span>
    </p>
    """
  end

  defp company(assigns) do
    ~H"""
    <%!-- The extra space keeps the choice apart from the permissions under it. --%>
    <fieldset class="mbs-3 mbe-2">
      <legend class="mx-auto text-center text-sm text-grey-600">
        {gettext("Choose the company %{client} will work in.", client: @client_name)}
      </legend>
      <div class="mbs-3 grid gap-2.5">
        <label
          :for={organization <- @organizations}
          class="flex cursor-pointer items-center gap-2.5 text-sm font-medium text-grey-900"
        >
          <input
            type="radio"
            name="organization_id"
            value={organization.id}
            checked={organization.id == @selected_id}
            class="size-4.5 shrink-0 appearance-none rounded-full border-2 border-grey-300 bg-white checked:border-5 checked:border-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
          />
          {organization.display_name}
        </label>
      </div>
    </fieldset>
    """
  end

  attr :text, :string, required: true
  attr :class, :any, default: nil
  slot :inner_block, required: true, doc: "the icon"

  defp permission(assigns) do
    ~H"""
    <li class={["flex items-start gap-3", @class]}>
      <span class="mbs-px text-grey-500" aria-hidden="true">{render_slot(@inner_block)}</span>
      {@text}
    </li>
    """
  end

  # The host is what a person can check. NormalizeRedirectUri admits only addresses with one.
  defp redirect_host(redirect_uri), do: URI.parse(redirect_uri).host
end
