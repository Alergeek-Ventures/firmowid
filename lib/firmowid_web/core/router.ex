defmodule FirmowidWeb.Core.Router do
  use FirmowidWeb, :router
  use AshAuthentication.Phoenix.Router
  use AshAuthentication.Phoenix.Oauth2Server.Router

  import FirmowidWeb.Development.StorybookRoutes
  import FirmowidWeb.Infrastructure.Plugs.RedirectTrailing
  import FirmowidWeb.Infrastructure.UserAuth
  import Oban.Web.Router
  import Phoenix.LiveDashboard.Router

  alias AshAuthentication.Phoenix.LiveSession
  alias AshAuthentication.Phoenix.Oauth2Server.BearerPlug
  alias AshAuthentication.Phoenix.Oauth2Server.RequireScopePlug
  alias Auth.Controllers.AuthController
  alias Auth.Controllers.RegistrationController
  alias Auth.Views.Login
  alias Auth.Views.SignInCode
  alias Delegations.Views.DelegationForm
  alias Firmowid.Core.IdentityProvider
  alias FirmowidMcp.Utilities.Authenticate
  alias FirmowidMcp.Utilities.ReadOnlyConnection
  alias FirmowidWeb.Core.Telemetry
  alias FirmowidWeb.Inbox.Hooks.LiveQueue
  alias FirmowidWeb.Infrastructure.Hooks.ConsentSync
  alias FirmowidWeb.Infrastructure.Hooks.CurrentPath
  alias FirmowidWeb.Infrastructure.Hooks.FeatureFlags
  alias FirmowidWeb.Infrastructure.Hooks.Locale
  alias FirmowidWeb.Infrastructure.Hooks.OnboardingDraft
  alias FirmowidWeb.Infrastructure.Hooks.RedirectAuthenticated
  alias FirmowidWeb.Infrastructure.Hooks.RequireOrganization
  alias FirmowidWeb.Infrastructure.Hooks.RequireSuperuser
  alias FirmowidWeb.Infrastructure.Hooks.RequireUser
  alias FirmowidWeb.Infrastructure.Hooks.Timezone
  alias FirmowidWeb.Infrastructure.Plugs.ApiKeyAuthentication
  alias FirmowidWeb.Onboarding.Hooks.RedirectToNewOnboarding
  alias Infrastructure.Controllers.AgentDiscovery
  alias Infrastructure.Controllers.LegacyIndex
  alias Invoicing.Controllers.KsefXml
  alias Invoicing.CostInvoices.Controllers.Pdf, as: CostInvoicePdf
  alias Invoicing.SalesInvoices.Controllers.Pdf
  alias Invoicing.SalesInvoices.Controllers.Shared
  alias Landing.Controllers.GuidesFeed
  alias Landing.Controllers.Preview
  alias Landing.Views.Guides
  alias Management.Controllers.EmploymentContract
  alias Management.Controllers.ProjectReport
  alias Management.Views.Counterparties
  alias Management.Views.CounterpartyForm
  alias Management.Views.CounterpartyMerge
  alias Management.Views.CounterpartySuggestions
  alias Management.Views.Employee
  alias Management.Views.Employees
  alias Management.Views.ProjectForm
  alias Management.Views.Projects
  alias Onboarding.Controllers.BankController
  alias Onboarding.Controllers.LoginController
  alias Onboarding.Views.Account
  alias Onboarding.Views.Flow
  alias Organization.Controllers.Switch
  alias Organization.Views.FirstSteps
  alias Timetracker.Controllers.Csv
  alias Transfers.Views.Batch

  pipeline :browser do
    plug :accepts, ["html"]
    plug :redirect_trailing_slash
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {FirmowidWeb.Infrastructure.Layouts, :root}
    plug FirmowidWeb.Auth.Plugs.ProviderPost
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug FirmowidWeb.Infrastructure.Plugs.ContentSecurityPolicy

    plug :load_from_session
    plug :restore_remembered_session
    plug :validate_impersonated_session
    plug FirmowidWeb.Auth.Plugs.KeepSignedIn
    plug :restore_live_socket_id
    plug :set_actor, :user
    plug FirmowidWeb.Infrastructure.Plugs.Locale
  end

  # Runs before :browser on the sign-out. A token the session no longer knows comes from a sign-out
  # that has already happened (a second quick click, another tab): it only leads home, so the
  # visitor never meets the CSRF error page, and :browser's protection still guards every
  # sign-out that changes anything.
  # sobelow_skip ["Config.CSRF"]
  # The session is read only to compare the token; :browser's :protect_from_forgery follows.
  pipeline :sign_out do
    plug :fetch_session
    plug :leave_stale_sign_out
  end

  # The sign-up flow: the account screens of visitors without one, and a draft token for the answers of the steps.
  pipeline :onboarding do
    plug FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
    plug FirmowidWeb.Onboarding.Plugs.ClientAddress
  end

  # A sign-in code that creates an account gives it the password chosen before, and connects the
  # provider account whose address it proves.
  pipeline :pending_sign_in do
    plug FirmowidWeb.Auth.Plugs.PendingPassword
    plug FirmowidWeb.Auth.Plugs.PendingIdentity
    plug FirmowidWeb.Auth.Plugs.ProviderConnection
  end

  pipeline :api do
    plug BearerPlug,
      oauth2_server: Firmowid.Oauth2Server,
      required?: true,
      scope: "api"

    plug RequireScopePlug,
      oauth2_server: Firmowid.Oauth2Server,
      scope: "api"

    plug Authenticate
    plug ReadOnlyConnection
  end

  # A program of an organization, with one of its API keys (see `Firmowid.Core.ApiKey`).
  pipeline :api_key do
    plug :accepts, ["json"]
    plug ApiKeyAuthentication
  end

  pipeline :oauth_api do
    plug :accepts, ["json"]
    plug FirmowidMcp.Utilities.PublicClientAuthentication
    plug FirmowidMcp.Utilities.TokenOrganization
  end

  pipeline :oauth_request_normalization do
    plug FirmowidMcp.Utilities.NormalizeRedirectUri
    plug FirmowidMcp.Utilities.DefaultAuthorizationScope
  end

  pipeline :oauth_consent do
    plug FirmowidWeb.Auth.Utilities.ConsentOrganization
  end

  pipeline :health do
    ## Authentication routes (Ash Authentication)
    # Consent must be registered before `forward "/oauth"` below. Phoenix
    # first-match-wins, and the protocol router would 404 `/oauth/authorize`.
    plug :accepts, ["json"]
  end

  pipeline :mcp do
    plug BearerPlug,
      oauth2_server: Firmowid.Oauth2Server,
      required?: true,
      scope: "mcp"

    plug RequireScopePlug,
      oauth2_server: Firmowid.Oauth2Server,
      scope: "mcp"

    plug Authenticate
  end

  scope "/", FirmowidWeb do
    pipe_through :health

    get "/health", Infrastructure.Controllers.Health, :check
  end

  # Stripe signs its events instead of sending a session or a CSRF token.
  scope "/", FirmowidWeb do
    post "/webhooks/stripe", Billing.Controllers.StripeWebhook, :create
    post "/webhooks/stripe/app", Settings.Controllers.StripeAppWebhook, :create
  end

  # The unsubscribe button of a mail program sends neither; the token is the permission.
  scope "/", FirmowidWeb do
    post "/rezygnacja-z-nowosci/:token", Settings.Controllers.NewsOptOut, :create
  end

  pipeline :agent_discovery_links do
    plug :put_agent_discovery_links
  end

  # Runs before `:browser`, whose `accepts ["html"]` answers 406 to markdown requests.
  pipeline :markdown_home do
    plug :serve_markdown_home
  end

  scope "/", FirmowidWeb do
    get "/.well-known/openai-apps-challenge", Infrastructure.Controllers.OpenaiChallenge, :show
    get "/.well-known/security.txt", Infrastructure.Controllers.SecurityTxt, :show
    # Served here, not from priv/static, so pages before their publish date stay out.
    get "/llms.txt", AgentDiscovery, :llms_txt
    # Outside `:browser`, whose `accepts ["html"]` answers 406 to feed readers asking for RSS.
    get "/poradnik/rss.xml", GuidesFeed, :index
    get "/.well-known/ai-catalog.json", AgentDiscovery, :ai_catalog
    get "/.well-known/api-catalog", AgentDiscovery, :api_catalog
    get "/.well-known/agent-skills/index.json", AgentDiscovery, :agent_skills
    get "/.well-known/agent-skills/firmowid-mcp/SKILL.md", AgentDiscovery, :agent_skill
    # Pre-final SEP-2127 location, still probed by isitagentready.com.
    get "/.well-known/mcp/server-card.json", AgentDiscovery, :server_card
    options "/.well-known/mcp/server-card.json", AgentDiscovery, :preflight
    # Must precede the bearer-protected `/mcp` forward below.
    get "/mcp/server-card", AgentDiscovery, :server_card
    options "/mcp/server-card", AgentDiscovery, :preflight
  end

  scope "/", FirmowidWeb do
    ## MCP resource server
    pipe_through [:browser, :pending_sign_in]

    # Above auth_routes, whose forward of /auth takes every method.
    for provider <- IdentityProvider.all() do
      post "/auth/user/#{provider}", AuthController, :start_provider, assigns: %{identity_provider: provider}
    end

    # An account with a password is made only once a code proved its address, never by the
    # password strategy's own route.
    post "/auth/user/password/register", RegistrationController, :closed

    auth_routes(AuthController, Firmowid.Core.User, path: "/auth")
  end

  scope "/", FirmowidWeb do
    pipe_through [:sign_out, :browser]

    delete "/wyloguj", AuthController, :sign_out
  end

  scope "/", FirmowidWeb do
    pipe_through :browser

    post "/zaloguj-ponownie", AuthController, :sign_in_again
    delete "/admin/impersonacja", Admin.Controllers.Impersonation, :delete
    post "/jezyk", Infrastructure.Controllers.Locale, :update
  end

  scope "/", FirmowidWeb do
    pipe_through [:browser, :oauth_request_normalization, :oauth_consent]

    oauth2_server_consent_routes(
      oauth2_server: Firmowid.Oauth2Server,
      consent_view: FirmowidWeb.Auth.Components.McpConsent
    )
  end

  scope "/" do
    pipe_through [:oauth_api, :oauth_request_normalization]

    forward "/oauth", FirmowidMcp.Utilities.RefreshTokenTransaction, oauth2_server: Firmowid.Oauth2Server

    forward "/.well-known", AshAuthentication.Phoenix.Oauth2Server.ProtocolRouter,
      oauth2_server: Firmowid.Oauth2Server,
      well_known?: true
  end

  scope "/api/timetracker" do
    pipe_through :api

    forward "/", FirmowidWeb.Timetracker.Api
  end

  # The public API's description, readable before anyone has a key.
  scope "/api/v1" do
    get "/openapi.json", FirmowidWeb.Api.Controllers.Tools, :open_api
    get "/docs", OpenApiSpex.Plug.SwaggerUI, path: "/api/v1/openapi.json"
  end

  scope "/api/v1", FirmowidWeb.Api.Controllers do
    pipe_through :api_key

    post "/:tool", Tools, :run
  end

  scope "/mcp" do
    pipe_through :mcp

    forward "/", FirmowidMcp.Router,
      tools: Firmowid.AiTools.mcp(),
      mcp_resources: [:issue_invoice, :issue_correction, :issue_pro_forma]
  end

  # Tools for people without an account; the gate keeps them off in production.
  scope "/mcp-bez-konta" do
    pipe_through FirmowidMcp.Guest.Gate

    forward "/", AshAi.Mcp.Router, FirmowidMcp.Guest.server_options()
  end

  scope "/admin" do
    pipe_through [:browser, :require_authenticated_user_with_organization, :require_superuser]

    post "/rozliczenia/:org_id/impersonacja", FirmowidWeb.Admin.Controllers.Impersonation, :create

    get "/zgloszenia/:organization_id/:id/:filename",
        FirmowidWeb.Admin.Controllers.SupportAttachment,
        :show

    if Mix.env() != :dev do
      live_dashboard "/dashboard",
        metrics: Telemetry,
        csp_nonce_assign_key: :csp_nonce,
        # Canonical policy: Google accounts auto-link only when provider email is verified
        # and matches an existing user email (enforced in User.register_with_google).
        # TODO: Make this auto-link policy opt-in per organization.
        # TODO: Add explicit UX flow for linking different-email Google and password accounts.
        on_mount: [
          LiveSession,
          {RequireOrganization, :default},
          {RequireSuperuser, :default}
        ]

      ## Organization onboarding (authenticated, with or without an organization)

      oban_dashboard("/oban",
        oban_name: Oban,
        csp_nonce_assign_key: :csp_nonce,
        on_mount: [
          LiveSession,
          {RequireOrganization, :default},
          {RequireSuperuser, :default}
        ]
      )
    end

    ash_authentication_live_session :admin,
      on_mount: [
        Locale,
        {RequireOrganization, :default},
        {RequireSuperuser, :default},
        {FeatureFlags, :default},
        {CurrentPath, :save_request_uri},
        Timezone
      ] do
      live "/rozliczenia", FirmowidWeb.Admin.Views.Organizations, :index
      live "/rozliczenia/:org_id", FirmowidWeb.Admin.Views.Settlement, :show
      live "/konta", FirmowidWeb.Admin.Views.Accounts, :index
      live "/nowosci", FirmowidWeb.Admin.Views.News, :index
    end
  end

  # Development tools, open without signing in.
  if Mix.env() == :dev do
    scope "/admin" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: Telemetry, csp_nonce_assign_key: :csp_nonce
      oban_dashboard("/oban", oban_name: Oban, csp_nonce_assign_key: :csp_nonce)

      forward "/mailbox", Plug.Swoosh.MailboxPreview, csp_nonce_assign_key: %{script: :csp_nonce, style: :csp_nonce}
    end

    storybook_routes("/development/storybook")
  end

  scope "/", FirmowidWeb do
    pipe_through [:browser, :require_authenticated_user_for_onboarding]

    ash_authentication_live_session :onboarding,
      on_mount: [
        Locale,
        {RequireUser, :default},
        {RedirectToNewOnboarding, :setup},
        {FeatureFlags, :default},
        {CurrentPath, :save_request_uri}
      ] do
      live "/organizacja", Organization.Views.Index, :index
    end
  end

  scope "/", FirmowidWeb do
    pipe_through [
      :browser,
      :require_authenticated_user_with_organization,
      :require_accepted_terms
    ]

    post "/organizacja/przelacz", Switch, :switch

    get "/organizacja/:organizacja/sprzedazowe/:id",
        Switch,
        :open_sales_invoice

    post "/zmiana-regulaminu/decyzja", Terms.Controllers.Decision, :create
    get "/abonament/powrot", Billing.Controllers.CheckoutReturn, :show
    get "/ustawienia/integracje/stripe/polacz", Settings.Controllers.StripeApp, :connect
    get "/obrazy/:id/:width", Infrastructure.Controllers.Picture, :show
    get "/logotypy/:domain", Infrastructure.Controllers.CompanyLogo, :show
    get "/kosztowe/:id/pobierz", CostInvoicePdf, :pdf
    get "/kosztowe/:id/pdf", CostInvoicePdf, :preview
    get "/kosztowe/:id/pobierz-zestaw", CostInvoicePdf, :archive
    get "/kosztowe/:id/xml-z-ksef", KsefXml, :cost_invoice
    get "/sprzedazowe/:id/pobierz", Pdf, :pdf
    get "/sprzedazowe/:id/pdf", Pdf, :preview
    get "/sprzedazowe/:id/e-faktura", Invoicing.SalesInvoices.Controllers.EInvoice, :download
    get "/sprzedazowe/:id/xml-z-ksef", KsefXml, :sales_invoice
    get "/sprzedazowe/:id/upo", KsefXml, :upo
    get "/pro-forma/:id/pobierz", Invoicing.ProFormas.Controllers.Pdf, :pdf
    get "/pobierz-miesiac", Infrastructure.Controllers.FileDownload, :batch
    get "/czasosledz/projekty/csv", Csv, :salaries
    get "/czasosledz/projekty/:id/csv", Csv, :project
    get "/zarzadzanie/projekty/:id/raport", ProjectReport, :show
    get "/zarzadzanie/projekty/:id/raport/pdf", ProjectReport, :pdf
    get "/zarzadzanie/umowy/:id", EmploymentContract, :download
    get "/czasosledz/ewidencja/:date/pdf", HoursRecord.Controllers.Record, :pdf
    get "/czasosledz/ewidencja/:date/podglad", HoursRecord.Controllers.Record, :preview
    get "/czasosledz/ewidencja/:id", HoursRecord.Controllers.Record, :download
    get "/delegacje/:reference/rozliczenie/pobierz", Delegations.Controllers.Settlement, :download

    get "/zarzadzanie/pracownicy/:employee_id/delegacje/:reference/pdf",
        Management.Controllers.DelegationOrder,
        :pdf

    get "/zarzadzanie/pracownicy/:employee_id/delegacje/:reference/pobierz-zestaw",
        Management.Controllers.DelegationArchive,
        :download

    if Mix.env() == :dev do
      get "/development/mcp", Development.Controllers.Mcp, :index
    end

    ash_authentication_live_session :with_org,
      on_mount: [
        Locale,
        {RequireOrganization, :default},
        {RequireOrganization, :terms},
        {FirmowidWeb.Infrastructure.Hooks.SessionRecording, :default},
        {FeatureFlags, :default},
        {RequireOrganization, :first_steps},
        {RequireOrganization, :plan_limit},
        {CurrentPath, :save_request_uri},
        Timezone,
        {LiveQueue, :default}
      ] do
      live "/skrzynka", Inbox.Views.Index, :index
      live "/asystent", Assistant.Views.Index, :index
      live "/fakturowanie", Invoicing.Views.Index, :index
      live "/fakturowanie/przelewy", Batch, :cost_invoices
      live "/kosztowe/:id", Invoicing.CostInvoices.Views.Show, :show

      live "/sprzedazowe", Invoicing.SalesInvoices.Views.Creator
      live "/sprzedazowe/:id/podsumowanie", Invoicing.SalesInvoices.Views.Summary, :summary
      live "/sprzedazowe/:id/edytuj", Invoicing.SalesInvoices.Views.Edit, :edit
      live "/sprzedazowe/:id", Invoicing.SalesInvoices.Views.Show, :show
      live "/pro-forma/:id", Invoicing.ProFormas.Views.Show, :show
      live "/prognozy-faktur/:id/edytuj", Invoicing.ExpectedInvoices.Views.Edit, :edit
      live "/prognozy-faktur/:id", Invoicing.ExpectedInvoices.Views.Show, :show
      live "/faktury-cykliczne/:id", Invoicing.RecurringInvoices.Views.Settings, :edit
      live "/transakcje/:id", Invoicing.Transactions.Views.Show, :show

      live "/analiza", Analysis.Views.Dashboard, :index

      live "/czasosledz", Timetracker.Views.Index, :index
      live "/czasosledz/ewidencja", HoursRecord.Views.Index, :index
      live "/ustawienia", Settings.Views.Index, :index
      live "/ustawienia/:section", Settings.Views.Index, :index
      live "/ustawienia/integracje/:integration", Settings.Views.Index, :index
      live "/delegacje/dodaj", DelegationForm, :new
      live "/delegacje/:reference/edycja", DelegationForm, :edit
      live "/delegacje/:reference", Delegations.Views.Delegation, :show

      # Admin-only pages require the admin themselves (see RequireAdmin).
      live "/pierwsze-kroki", FirstSteps, :index
      live "/pierwsze-kroki/bank/powrot/:institution", FirstSteps, :index
      live "/limit-planu", Billing.Views.PlanLimit, :index
      live "/zmiana-regulaminu", Terms.Views.Amendment, :index
      live "/ustawienia/bank/dodaj", BankSync.Views.Create, :index
      live "/zarzadzanie/pracownicy", Employees, :index
      live "/zarzadzanie/pracownicy/archiwum", Employees, :archive
      live "/zarzadzanie/pracownicy/przelewy", Batch, :payouts
      live "/zarzadzanie/pracownicy/:id", Employee, :projects
      live "/zarzadzanie/pracownicy/:id/profil", Employee, :profile
      live "/zarzadzanie/pracownicy/:id/dokumenty", Employee, :documents
      live "/zarzadzanie/pracownicy/:id/urlopy", Employee, :leaves
      live "/zarzadzanie/pracownicy/:id/delegacje", Employee, :delegations

      live "/zarzadzanie/pracownicy/:id/delegacje/:reference",
           Management.Views.Delegation,
           :show

      live "/zarzadzanie/pracownicy/:id/delegacje/:reference/edycja",
           DelegationForm,
           :edit

      live "/zarzadzanie/kontrahenci", Counterparties, :index
      live "/zarzadzanie/kontrahenci/archiwum", Counterparties, :archive
      live "/zarzadzanie/kontrahenci/do-przejrzenia", CounterpartySuggestions, :index
      live "/zarzadzanie/kontrahenci/dodaj", CounterpartyForm, :new
      live "/zarzadzanie/kontrahenci/:id", Management.Views.Counterparty, :show
      live "/zarzadzanie/kontrahenci/:id/edycja", CounterpartyForm, :edit
      live "/zarzadzanie/kontrahenci/:id/polacz", CounterpartyMerge, :new
      live "/zarzadzanie/projekty", Projects, :index
      live "/zarzadzanie/projekty/archiwum", Projects, :archive
      live "/zarzadzanie/projekty/dodaj", ProjectForm, :new
      live "/zarzadzanie/projekty/:id", Management.Views.Project, :show
      live "/zarzadzanie/projekty/:id/edycja", ProjectForm, :edit

      if Mix.env() == :dev do
        live "/development", Development.Views.Index, :index
        live "/development/skrzynka", Development.Views.InboxScenarios, :index
        live "/development/modale", Development.Views.Modals, :index
        live "/development/toasty", Development.Views.Toasts, :index
      end
    end
  end

  # The old sign-up page: the new flow takes its visitors (see `RedirectToNewOnboarding`).
  scope "/", FirmowidWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    ash_authentication_live_session :registration_entry,
      on_mount: [
        Locale,
        {RedirectToNewOnboarding, :registration},
        {RedirectAuthenticated, :default},
        {CurrentPath, :save_request_uri},
        Timezone
      ] do
      live "/zarejestruj", Auth.Views.Registration, :new
    end
  end

  scope "/", FirmowidWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    ash_authentication_live_session :guest,
      on_mount: [
        Locale,
        {RedirectAuthenticated, :default},
        {CurrentPath, :save_request_uri},
        Timezone
      ] do
      live "/zaloguj", Login, :new
      live "/zaloguj-haslem", Login, :password
      live "/zaloguj-kodem", SignInCode, :new
      live "/resetuj-haslo", Auth.Views.ForgotPassword, :new
      live "/resetuj-haslo/:token", Auth.Views.ResetPassword, :edit
    end
  end

  # The account comes first: Google, a code or a password, whichever the visitor chooses. An account that
  # has a company goes to the app (see `RedirectAuthenticated`), one that has none to the welcome screen.
  scope "/", FirmowidWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated, :onboarding]

    ash_authentication_live_session :registration_account,
      on_mount: [
        Locale,
        {RedirectAuthenticated, :default},
        {CurrentPath, :save_request_uri},
        {ConsentSync, :default},
        Timezone
      ] do
      live "/rejestracja", Account, :account
      live "/rejestracja/e-mail", Account, :email
      live "/rejestracja/haslo", Account, :password
      live "/rejestracja/kod", Account, :code
    end

    for provider <- IdentityProvider.all() do
      post "/rejestracja/#{provider}", LoginController, :provider, assigns: %{identity_provider: provider}
    end

    post "/rejestracja/kod", LoginController, :code
    post "/rejestracja/haslo", LoginController, :password
    post "/rejestracja/haslo/kod", LoginController, :password_code
    post "/zarejestruj", RegistrationController, :create
  end

  scope "/", FirmowidWeb do
    pipe_through [:browser, :onboarding]

    ash_authentication_live_session :registration,
      on_mount: [
        Locale,
        {CurrentPath, :save_request_uri},
        {OnboardingDraft, :default},
        {ConsentSync, :default}
      ] do
      live "/rejestracja/start", Flow, :start
      live "/rejestracja/nip", Flow, :company
      live "/rejestracja/ksef", Flow, :ksef
      live "/rejestracja/bank", Flow, :bank
      live "/rejestracja/bank/polaczono", Onboarding.Views.BankElsewhere, :index
      live "/rejestracja/plan", Flow, :plan
      live "/rejestracja/zespol", Flow, :team
      live "/rejestracja/gotowe", Onboarding.Views.Ready, :index
    end

    get "/rejestracja/bank/powrot/:institution", BankController, :return
  end

  # The logo of a bank is public and needs no session of the flow, nor a draft cookie.
  scope "/", FirmowidWeb do
    pipe_through [:browser]

    get "/banki/:id/logotyp", Infrastructure.Controllers.BankLogo, :show
  end

  scope "/faktura", FirmowidWeb do
    pipe_through [:browser]

    get "/:token", Shared, :show
    get "/:token/pdf", Shared, :pdf
  end

  scope "/", FirmowidWeb do
    pipe_through [:markdown_home, :browser, :agent_discovery_links]

    get "/index.html", LegacyIndex, :index
    get "/funkcje/faktury-ksef", LegacyIndex, :invoicing
    get "/funkcje/fakturowanie", LegacyIndex, :invoicing
    get "/funkcje/urlopy", LegacyIndex, :leave
    get "/funkcje/asystent", LegacyIndex, :assistant
    get "/funkcje/projekty", LegacyIndex, :projects
    get "/funkcje/open-source", LegacyIndex, :open_source
    get "/poradnik/program-do-faktur-bez-abonamentu", LegacyIndex, :free_programs
    get "/poradnik/alternatywa-dla-wfirmy", LegacyIndex, :wfirma_alternative
    get "/poradnik/czy-trzeba-kupowac-program-do-ksef", LegacyIndex, :ministry_tools
    get "/poradnik/program-do-faktur-dla-firmy-uslugowej", LegacyIndex, :service_firm_program
    get "/poradnik/aplikacja-mobilna-ksef", LegacyIndex, :ministry_tools
    get "/poradnik/alternatywa-dla-infaktu", LegacyIndex, :infakt_alternative
    get "/poradnik/faktury-ksef-chatgpt-claude-mcp", LegacyIndex, :ai_guide
    get "/poradnik/firma-uslugowa-2027", LegacyIndex, :service_firm_2027
    get "/poradnik/alternatywa-dla-fakturowni", LegacyIndex, :fakturownia_alternative
    get "/sitemap.xml", Infrastructure.Controllers.Sitemap, :index
    get "/", Preview, :home
    get "/landing", Preview, :landing
    get "/landing/bonobo", Preview, :landing_bonobo
    get "/historie/bonobo", Preview, :bonobo
    get "/ksef", Preview, :ksef
    get "/kalkulator-rentownosci-projektu", Preview, :profitability_calculator
    get "/o-nas", Preview, :about

    ash_authentication_live_session :public,
      on_mount: [
        Locale,
        {CurrentPath, :save_request_uri},
        Timezone
      ] do
      live "/abonament-wygasl", Auth.Views.ExpiredSubscription
      live "/konto-wylaczone", Auth.Views.DisabledAccount
      live "/potwierdz-email/:token", Auth.Views.ConfirmEmail, :edit
      live "/rezygnacja-z-nowosci/:token", Settings.Views.NewsOptOut
      live "/cennik", Landing.Views.Index, :pricing
      live "/funkcje", Landing.Views.Index, :features
      live "/funkcje/:slug", Guides, :feature
      live "/faq", Landing.Views.Index, :faq
      live "/integracje", Landing.Views.Integrations
      live "/zasady-powierzenia", Landing.Views.DataProcessingTerms
      live "/kontakt", Landing.Views.Contact
      live "/open-source", Guides, :open_source
      live "/poradnik", Guides, :index
      live "/poradnik/:slug", Guides, :show
      live "/pomoc", Guides, :help_index
      live "/pomoc/:slug", Guides, :help
      live "/blog", Guides, :news_index
      live "/blog/:slug", Guides, :news
      live "/polityka-prywatnosci", Landing.Views.PrivacyPolicy
      live "/regulamin", Landing.Views.TermsOfService
    end
  end

  defp put_agent_discovery_links(conn, _opts),
    do: put_resp_header(conn, "link", FirmowidWeb.Infrastructure.Controllers.AgentDiscovery.link_header())

  defp serve_markdown_home(%Plug.Conn{request_path: "/"} = conn, _opts) do
    if conn |> get_req_header("accept") |> Enum.any?(&String.contains?(&1, "text/markdown")),
      do: conn |> FirmowidWeb.Infrastructure.Controllers.AgentDiscovery.markdown_home(%{}) |> halt(),
      else: conn
  end

  defp serve_markdown_home(conn, _opts), do: conn

  # Plug itself judges the token; the request goes on unchanged to :browser, which checks it again.
  defp leave_stale_sign_out(conn, _opts) do
    _checked = protect_from_forgery(conn, [])
    conn
  rescue
    Plug.CSRFProtection.InvalidCSRFTokenError -> conn |> redirect(to: "/") |> halt()
  end
end
