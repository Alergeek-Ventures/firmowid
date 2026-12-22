defmodule FirmowidWeb.Onboarding.Components.StepPage do
  @moduledoc """
  The page every step of the sign-up flow shares: the header with the progress, the step's form on
  the left and the company card on the right. It is the page of the company's first steps (see
  `FirmowidWeb.Organization.Views.Index`): the same header, which stays at the top while the form
  scrolls, the same card, which stays where it is below it, the same stamps and the same bottom
  sheet on a phone and a tablet. Only what stands in the form, and the stamps the steps earn,
  is the sign-up flow's own.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Onboarding.Components.CardDrawer
  import FirmowidWeb.Organization.Components.CompanyCard
  import FirmowidWeb.Organization.Components.OnboardingHeader
  import FirmowidWeb.Organization.Components.OnboardingStep
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Onboarding.Navigation
  alias Phoenix.LiveView.Rendered

  @doc "Renders the page around the step's form (the inner block)."
  @spec step_page(map()) :: Rendered.t()
  attr :bars, :any, required: true, doc: "the filled bars of the header, or `:done`"
  attr :back, :any, default: nil, doc: "the previous step; the last one has none"
  attr :back_label, :string, default: nil, doc: "what the way back says; \"Back\" without it"
  attr :back_id, :string, default: "step-back"

  attr :still_title, :boolean,
    default: false,
    doc: "whether the title stands still and only what is under it comes in with each screen (the login screens)"

  attr :roomy_back, :boolean,
    default: false,
    doc: "24px between the back link and the title, as on the login screens in Figma (16px on the steps)"

  attr :reserve_back, :boolean,
    default: true,
    doc: "whether the place of the way back is kept when there is none; the last screen has it in Figma without"

  attr :back_patch, :boolean,
    default: false,
    doc: "whether the way back stays in the same LiveView"

  attr :step_id, :string,
    default: "step",
    doc: "names the step's panel, which enters anew with each one"

  attr :current_user, :any,
    default: nil,
    doc: "the signed-in account, which the header offers to log out"

  attr :account, :atom,
    default: nil,
    doc: "what the header offers on the right, from `current_user` unless given"

  attr :login_path, :string,
    default: "/zaloguj",
    doc: "where the header's \"Log in\" leads a visitor; only a visitor without an account sees it"

  attr :card, :map,
    required: true,
    doc: "`%{name:, legal_form:, rows:}`, see `CardData`"

  attr :drawer, :boolean,
    default: true,
    doc:
      "whether a phone or a tablet shows the card as a drawer; a screen with nothing on the card yet (the first one) has none"

  attr :stamps?, :boolean,
    default: true,
    doc: "whether the card carries the stamps; joining a team has none"

  attr :stamped, :list, default: []
  attr :pressed, :list, default: []

  attr :active, :atom,
    default: nil,
    doc: "the stamp the step is about, shown as waiting for its press"

  attr :preview, :list,
    default: [],
    doc: "the stamps shown faint before they are pressed"

  attr :register, :boolean, default: false, doc: "whether the card's data came from the register"
  attr :edit, :any, default: nil, doc: "the event that starts correcting the data, or false"

  slot :inner_block, required: true
  slot :action, doc: "the step's main action, repeated in the bottom sheet"

  def step_page(assigns) do
    account = assigns.account || if(assigns.current_user, do: :member, else: :guest)
    name = company_name(assigns.card)

    rows = card_rows(assigns.card.rows, assigns.register)

    assigns =
      assign(assigns,
        header_account: if(account == :member, do: nil, else: account),
        name: name,
        rows: rows,
        stamps: if(assigns.stamps?, do: sheet_stamps(assigns), else: [])
      )

    ~H"""
    <div
      class={
        [
          "min-h-screen w-full bg-grey-100",
          # The closed drawer is 163px high, 205px with a company name on three lines.
          @drawer && "[--onboarding-page-pb:max(220px,calc(207px+var(--cookie-banner-h,0px)))]",
          !@drawer && "[--onboarding-page-pb:max(48px,var(--cookie-banner-h,0px))]"
        ]
      }
      data-onboarding-flow
      phx-mounted={!@drawer && JS.set_attribute({"data-drawer-seen", "0"}, to: "html")}
    >
      <%!-- Forwards the cookie banner's answer to the view (see `FirmowidWeb.Infrastructure.Hooks.ConsentSync`). --%>
      <div id="onboarding-consent-sync" phx-hook="ConsentSync" hidden></div>
      <.onboarding_header
        home
        account={@header_account}
        account_email={@current_user && to_string(@current_user.email)}
        login_path={@login_path}
        centered
        step={@bars}
        step_count={Navigation.step_count()}
        back={@back && if(@back_patch, do: @back, else: {:navigate, @back})}
      />

      <div class="mx-auto flex w-full max-w-[1440px] flex-col gap-8 pt-8 max-lg:pt-6">
        <div class="flex w-full flex-col gap-10 px-4 pb-(--onboarding-page-pb) sm:px-8 lg:mx-0 lg:max-w-none lg:flex-row lg:items-start lg:justify-between lg:gap-(--onboarding-column-gap) lg:pr-(--onboarding-gutter-right) lg:pb-12 lg:pl-(--onboarding-gutter-left)">
          <section
            id="onboarding-step-section"
            phx-hook=".ShowError"
            class={
              [
                "mx-auto flex w-full max-w-[640px] flex-col gap-4 lg:mx-0 lg:w-[404px] lg:max-w-none lg:shrink-0 lg:pb-[calc(var(--cookie-banner-h,0px)-3rem)]",
                # The title stands at the same height on every screen: the place of the way back is always kept,
                # and the login screens, which put 8px more under it, take them off the top.
                if(@roomy_back, do: "pt-2 lg:pt-0", else: "pt-2")
              ]
            }
          >
            <.link
              :if={@back}
              id={@back_id}
              kind="unstyled"
              navigate={if(!@back_patch, do: @back)}
              patch={if(@back_patch, do: @back)}
              class={[
                "group flex w-fit items-center gap-1 rounded text-sm/[1.125rem] font-medium text-grey-700 transition-colors hover:text-grey-900 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black max-lg:hidden",
                @roomy_back && "mb-2"
              ]}
            >
              <Lucideicons.chevron_left class="size-4 text-black" aria-hidden="true" />
              <span>{@back_label || pgettext("registration", "Back")}</span>
            </.link>

            <div
              :if={is_nil(@back) and @reserve_back}
              class={["h-4.5 max-lg:hidden", @roomy_back && "mb-2"]}
              aria-hidden="true"
            >
            </div>

            <.onboarding_step id={@step_id} still_title={@still_title}>
              <div class="flex flex-col gap-6">{render_slot(@inner_block)}</div>
            </.onboarding_step>
          </section>

          <%!-- The card stands in the same place on every step. The negative margin lets it use the page's
          bottom padding, so scrolling a low window does not push it up (which the next step's scroll back to
          the top would then show as a moving card). --%>
          <div class="mx-auto hidden w-full max-w-[640px] lg:sticky lg:top-[calc(var(--onboarding-header-h)+2rem)] lg:mx-0 lg:-mb-12 lg:block lg:w-auto lg:max-w-[640px] lg:min-w-0 lg:flex-1">
            <%!-- One size on every screen, so the card stays where it is from step to step. --%>
            <.company_card
              id="company-card"
              name={@name}
              rows={@rows}
              size={:full}
              steady
              stamps_layout={:end}
            >
              <:stamps :let={card} :if={@stamps?}>
                <%= cond do %>
                  <% :ksef in @stamped -> %>
                    <.done_stamp
                      faint
                      card={card}
                      label="KSeF"
                      rotate={-5}
                      pressed={:ksef in @pressed}
                    />
                  <% :ksef in @preview -> %>
                    <.done_stamp card={card} label="KSeF" rotate={-5} preview faint />
                  <% @card[:ksef_state] == :connecting -> %>
                    <.stamp_place label="KSeF" hint={connecting_hint()} state={:pending} />
                  <% @active == :ksef -> %>
                    <.stamp_place label="KSeF" hint={gettext("waiting for a stamp")} state={:active} />
                  <% true -> %>
                    <.stamp_place label="KSeF" hint={gettext("step %{number}", number: 3)} />
                <% end %>
                <%= cond do %>
                  <% :bank in @stamped -> %>
                    <.done_stamp
                      faint
                      card={card}
                      label={gettext("Bank")}
                      rotate={3}
                      pressed={:bank in @pressed}
                    />
                  <% @card[:bank_state] == :connecting -> %>
                    <.stamp_place label={gettext("Bank")} hint={connecting_hint()} state={:pending} />
                  <% @active == :bank -> %>
                    <.stamp_place
                      label={gettext("Bank")}
                      hint={gettext("waiting for a stamp")}
                      state={:active}
                    />
                  <% true -> %>
                    <.stamp_place label={gettext("Bank")} hint={gettext("step %{number}", number: 4)} />
                <% end %>
              </:stamps>
              <%!-- Without stamps the rows stand where they do on every step. --%>
              <:stamps :if={not @stamps?}>
                <div class="invisible col-span-3 h-[153px]" aria-hidden="true"></div>
              </:stamps>
            </.company_card>
          </div>
        </div>
      </div>

      <.card_drawer
        :if={@drawer}
        faint
        id="card-sheet"
        name={@name}
        rows={@rows}
        register={@register}
        edit={@edit || nil}
        stamps={@stamps}
        closed_class={[@action != [] && "min-h-[163px]"]}
      >
        <:action :if={@action != []}>{render_slot(@action)}</:action>
      </.card_drawer>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".ShowError">
        // A save the step refused: its message may stand below the fold, or under the drawer of a phone. The
        // field named invalid (or what `to` names) is brought to the middle of what is in sight, and a field
        // takes the focus.
        export default {
          mounted() {
            this.handleEvent("onboarding:show-error", ({ to }) => {
              // A frame later: after a submit LiveView gives the focus back to the field it was on, which
              // would cut the scroll short.
              requestAnimationFrame(() => {
                const target = this.el.querySelector(to || "[aria-invalid='true']");
                if (!target) return;
                if (target.matches("input, select, textarea")) target.focus({ preventScroll: true });
                const still = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
                target.scrollIntoView({ block: "center", behavior: still ? "instant" : "smooth" });
              });
            });
          },
        };
      </script>
    </div>
    """
  end

  defp company_name(%{name: nil}), do: nil
  defp company_name(%{name: name, legal_form: nil}), do: name
  defp company_name(%{name: name, legal_form: form}), do: name <> " " <> form

  # The card always has its three rows, blank where the visitor has not given the data yet. What the
  # register gave stands as plain text: the green highlighter of the first steps is not used here.
  defp card_rows(rows, _register?) do
    for label <- ["NIP", gettext("Address"), "VAT"] do
      value = Enum.find_value(rows, &(&1.label == label && &1.value))
      %{label: label, value: value, fresh: false}
    end
  end

  defp sheet_stamps(assigns) do
    [ksef_sheet_stamp(assigns), bank_sheet_stamp(assigns)]
  end

  defp ksef_sheet_stamp(%{stamped: stamped, card: card}) do
    {state, hint} =
      cond do
        :ksef in stamped -> {:done, ""}
        card[:ksef_state] == :connecting -> {:waiting, connecting_hint()}
        true -> {:waiting, gettext("step %{number}", number: 3)}
      end

    %{state: state, rotate: 3, label: "KSeF", hint: hint}
  end

  @doc "The button that goes on from a connection step the visitor entered when it was already made."
  @spec next_step_button(map()) :: Rendered.t()
  attr :step, :atom, required: true
  attr :id, :string, default: nil
  attr :class, :any, default: nil

  def next_step_button(assigns) do
    ~H"""
    <.button
      id={@id}
      variant="special"
      type="button"
      phx-click="dalej"
      phx-value-step={@step}
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {pgettext("registration", "Continue")}
      <.figma_icon name="chevron_right" class="size-5" />
    </.button>
    """
  end

  defp bank_sheet_stamp(%{stamped: stamped, card: card}) do
    {state, hint} =
      cond do
        :bank in stamped -> {:done, ""}
        card[:bank_state] == :connecting -> {:waiting, connecting_hint()}
        true -> {:waiting, gettext("step %{number}", number: 4)}
      end

    %{state: state, rotate: -5, label: gettext("Bank"), hint: hint}
  end
end
