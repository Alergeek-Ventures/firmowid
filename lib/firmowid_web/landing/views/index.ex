defmodule FirmowidWeb.Landing.Views.Index do
  @moduledoc """
  Public landing, pricing, features, open-source and FAQ pages.
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Landing.Components.Faq
  import FirmowidWeb.Landing.Components.Hero
  import FirmowidWeb.Landing.Components.Pricing
  import FirmowidWeb.Landing.Components.Primitives
  import FirmowidWeb.Landing.Components.Sections

  alias Firmowid.Core
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Infrastructure.Layouts
  alias FirmowidWeb.Infrastructure.UserAuth

  # The release build time stands in for the last change of the home page content.
  @home_modified DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  @impl true
  def mount(_params, session, socket) do
    if socket.assigns.live_action == :home && socket.assigns[:current_user] &&
         Core.load_member(socket.assigns.current_user).member do
      {:ok,
       push_navigate(socket,
         to:
           UserAuth.signed_in_path_for_user(
             socket.assigns.current_user,
             session[UserAuth.organization_session_key()]
           )
       )}
    else
      {:ok,
       socket
       |> assign(metadata(socket.assigns.live_action))
       |> assign(public_marketing?: true)
       |> assign(billing_period: "monthly")
       |> assign(open_faq: nil), layout: false}
    end
  end

  @impl true
  def handle_event("set_billing_period", %{"period" => period}, socket) when period in ["monthly", "yearly"] do
    {:noreply, assign(socket, :billing_period, period)}
  end

  def handle_event("toggle_faq", %{"id" => id}, socket) do
    next_open = if socket.assigns.open_faq == id, do: nil, else: id
    {:noreply, assign(socket, :open_faq, next_open)}
  end

  @impl true
  @spec render(map()) :: Phoenix.LiveView.Rendered.t()
  def render(assigns) do
    ~H"""
    <div
      id="top"
      data-landing-page="true"
      data-landing-dark-surface={if @live_action == :open_source, do: true}
      class={[
        "min-h-screen text-[#0f0f0f] [--landing-accent:#8b3f13] [--landing-beige:#f0eae6] [--landing-line:#e6d7ce] [--landing-nav-height:--spacing(16)] motion-reduce:**:animate-none! motion-reduce:**:transition-none! lg:[--landing-nav-height:--spacing(24)] motion-reduce:[&_*::after]:animate-none! motion-reduce:[&_*::after]:transition-none! motion-reduce:[&_*::before]:animate-none! motion-reduce:[&_*::before]:transition-none! [&_a:focus-visible]:outline-2 [&_a:focus-visible]:outline-offset-4 [&_a:focus-visible]:outline-rust-600 [&_button:focus-visible]:outline-2 [&_button:focus-visible]:outline-offset-4 [&_button:focus-visible]:outline-rust-600 **:[[id]]:scroll-mt-[calc(var(--landing-nav-height)+var(--spacing)*6)]",
        if(@live_action == :open_source, do: "bg-[#0f0f0f]", else: "bg-grey-100")
      ]}
    >
      <.landing_navbar />

      <main>
        <h1
          :if={@live_action in [:pricing, :features]}
          class="mx-auto w-[calc(100%-var(--spacing)*8)] max-w-284.75 pt-18 text-3xl leading-[1.1] font-bold tracking-[-0.03em]"
        >
          {@page_title}
        </h1>
        <.hero_section :if={@live_action == :home} />
        <.top_metrics_section :if={@live_action == :home} />
        <.audience_section :if={@live_action == :home} />
        <.capabilities_section :if={@live_action in [:home, :features]} />
        <.assistants_section :if={@live_action in [:home, :features]} />
        <.proof_section :if={@live_action == :home} />
        <.how_it_works_section :if={@live_action == :home} />
        <.pricing_section :if={@live_action in [:home, :pricing]} billing_period={@billing_period} />
        <.open_source_section
          :if={@live_action in [:home, :open_source]}
          standalone?={@live_action == :open_source}
        />
        <.team_section :if={@live_action == :home} />
        <.faq_section
          :if={@live_action in [:home, :faq]}
          open_faq={@open_faq}
          structured_data?={@live_action == :faq}
          standalone?={@live_action == :faq}
        />
      </main>

      <.cta_footer />
    </div>
    """
  end

  defp metadata(:home) do
    [
      page_title: gettext("Firmowid - free KSeF invoices, banking and team time tracking"),
      meta_description: Layouts.product_description(),
      date_modified: @home_modified,
      structured_data: [faq_page(Endpoint.url() <> "/#faq")]
    ]
  end

  defp metadata(:pricing) do
    [
      page_title: gettext("Firmowid pricing — choose your plan"),
      meta_description:
        gettext("Compare the Free, Entrepreneur and Company plans. Monthly or annual billing, no hidden charges.")
    ]
  end

  defp metadata(:features) do
    [
      page_title: gettext("Firmowid features — KSeF, banking and your team"),
      meta_description: gettext("Invoices, transaction matching, time tracking, leave and business trips in one place.")
    ]
  end

  defp metadata(:open_source) do
    [
      page_title: gettext("Firmowid open source — self-hosted KSeF invoicing"),
      meta_description:
        gettext("Firmowid's source code is public under the AGPL-3.0 license. You can host it on your own server.")
    ]
  end

  defp metadata(:faq) do
    [
      page_title: gettext("Firmowid — frequently asked questions"),
      meta_description: gettext("Answers about KSeF, bank integrations, data security, migration and Firmowid plans.")
    ]
  end
end
