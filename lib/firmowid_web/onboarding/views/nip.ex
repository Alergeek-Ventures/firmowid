defmodule FirmowidWeb.Onboarding.Views.Nip do
  @moduledoc """
  The NIP step of the sign-up flow (Figma "04 – NIP"): the person types the company's NIP, and the company
  card beside the form fills in with what the register knows. Under the company's details the person
  says whether it is an active VAT payer or exempt from VAT, and for an exempt one the kind of
  exemption (and, for another basis, its legal basis). The register's answer is the default.

  The step has six faces, each driven by the assigns: waiting for a NIP, a NIP with a wrong
  check digit, a company found (and corrected by hand), a NIP the register does not know, and a
  register that does not answer.

  The lookup (`FirmowidWeb.Onboarding.Utilities.Registry`) runs in the background, so a visitor
  who types another NIP meanwhile is not answered with the old one. "This is my company" saves
  the answers in the visitor's onboarding draft and goes on to KSeF. Coming back to the page restores them. In development
  `FirmowidWeb.Onboarding.Utilities.DevPreview` can force each state with made-up data.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Inputs, only: [input: 1]
  import FirmowidWeb.Onboarding.Components.Field
  import FirmowidWeb.Onboarding.Components.Notice
  import FirmowidWeb.Onboarding.Components.Reveal
  import FirmowidWeb.Onboarding.Components.Segmented
  import FirmowidWeb.Onboarding.Components.StepPage
  import FirmowidWeb.Onboarding.Utilities.CardData, only: [abbreviate_form: 1, split_name: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.LegalForm
  alias Firmowid.Core.Nip
  alias Firmowid.Degradation
  alias Firmowid.Invoicing.VatExemption, as: VatExemptionTypes
  alias FirmowidWeb.Invoicing.Utilities.VatExemption
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Plugs.ClientAddress
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.DevPreview
  alias FirmowidWeb.Onboarding.Utilities.Registry
  alias FirmowidWeb.Organization.Components.CompanyCard
  alias Phoenix.LiveView.JS

  @manual [:corrected, :not_found, :unavailable, :manual]

  # The VAT answers a company starts from while the register has said nothing: an active payer, and for an exempt
  # one the small-business exemption of art. 113, which the first steps of the app default to.
  @vat_defaults [
    vat_payer?: true,
    exemption_type: "art_113",
    exemption_basis: "",
    basis_error: nil
  ]

  @impl true
  def mount(params, session, socket) do
    {:ok,
     socket
     |> assign(
       # A page of its own, without the app's padding.
       focused: true,
       no_padding: true,
       page_title: pgettext("registration", "Company NIP"),
       nip: "",
       company_name: "",
       display_name: "",
       address: "",
       lookup: :idle,
       company: nil,
       stamped: [],
       client_ip: session[ClientAddress.session_key()],
       user: socket.assigns[:current_user],
       notice_open?: true,
       # What the page is first drawn with does not animate; what changes afterwards does.
       animate?: false,
       derived?: false,
       focus_name?: false
     )
     |> assign(@vat_defaults)
     |> restore_draft()
     |> assign(DevPreview.forced_state(params))
     |> update(:nip, &CardData.format_nip/1)
     |> derive()}
  end

  # A visitor who comes back finds what they saved: the company as the register gave it, with
  # their corrections and their VAT answers.
  defp restore_draft(%{assigns: %{onboarding_draft: %{nip: nip} = draft}} = socket) when is_binary(nip) do
    snapshot = draft.registry_snapshot
    company = snapshot && company_from_snapshot(nip, snapshot)

    assign(socket,
      nip: nip,
      stamped: CardData.stamped(draft),
      vat_payer?: vat_payer_of(draft, company),
      exemption_type: draft.vat_exemption_type |> Kernel.||(:art_113) |> Atom.to_string(),
      exemption_basis: draft.vat_exemption_basis || "",
      company_name: draft.name || "",
      display_name:
        draft.display_name || (company && CompanyCard.suggested_display_name(draft.name || "")) ||
          "",
      address: draft.address || "",
      company: company,
      lookup: restored_lookup(company, draft)
    )
  end

  defp restore_draft(socket), do: socket

  # What the visitor answered stands; a draft without an answer is the register's.
  defp vat_payer_of(%{is_vat_payer: saved}, _company) when is_boolean(saved), do: saved
  defp vat_payer_of(_draft, company), do: register_vat_payer(company)

  # A company the register does not know, or whose status it does not give, starts as an active payer.
  defp register_vat_payer(%{vat_payer?: vat_payer?}) when is_boolean(vat_payer?), do: vat_payer?
  defp register_vat_payer(_company), do: true

  defp company_from_snapshot(nip, snapshot) do
    %{
      nip: nip,
      name: snapshot["name"],
      address: snapshot["address"],
      vat_payer?: snapshot["vat_payer"],
      activity: snapshot["activity"]
    }
  end

  defp restored_lookup(nil, _draft), do: :manual

  defp restored_lookup(company, draft) do
    if draft.name == company.name and draft.address == company.address,
      do: :found,
      else: :corrected
  end

  @impl true
  def handle_event("validate", params, socket) do
    {:noreply, socket |> apply_params(params) |> derive()}
  end

  def handle_event("edytuj", _params, socket) do
    company = socket.assigns.company

    {:noreply,
     socket
     |> assign(
       lookup: :corrected,
       company_name: company.name,
       address: company.address,
       notice_open?: true,
       focus_name?: true
     )
     |> derive()}
  end

  def handle_event("vat", %{"choice" => value}, socket) do
    {:noreply, socket |> assign(vat_payer?: value == "payer", basis_error: nil) |> derive()}
  end

  def handle_event("zamknij-komunikat", _params, socket) do
    {:noreply, assign(socket, :notice_open?, false)}
  end

  # A browser's autofill sends no change event, so what was submitted is taken as typed.
  def handle_event("dalej", params, socket) do
    socket = socket |> apply_params(params) |> derive()
    submit(socket)
  end

  defp submit(%{assigns: %{can_continue?: true}} = socket) do
    if basis_missing?(socket.assigns) do
      {:noreply,
       socket
       |> assign(:basis_error, gettext("Provide the legal basis for the VAT exemption."))
       |> push_event("onboarding:show-error", %{})}
    else
      {:noreply, socket |> save_draft() |> push_patch(to: Navigation.next_path(:company))}
    end
  end

  defp submit(socket), do: {:noreply, socket}

  # The legal basis of the other kind is required, as the company asks it of itself: spaces alone are none.
  defp basis_missing?(%{vat_payer?: false, exemption_type: "other", exemption_basis: basis}), do: String.trim(basis) == ""

  defp basis_missing?(_assigns), do: false

  @impl true
  def handle_async(:look_up, {:ok, {nip, outcome}}, socket) do
    if socket.assigns.lookup == :loading and Nip.normalize_digits(socket.assigns.nip) == nip do
      capture_nip_checked(socket, outcome)
      {:noreply, socket |> apply_outcome(nip, outcome) |> derive()}
    else
      {:noreply, socket}
    end
  end

  # A lookup for a NIP the visitor changed meanwhile; `look_up/1` has already started the step over.
  def handle_async(:look_up, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:look_up, {:exit, reason}, socket) do
    Degradation.report(reason, :company_lookup)
    capture_nip_checked(socket, :unavailable)
    {:noreply, socket |> assign(lookup: :unavailable, notice_open?: true) |> derive()}
  end

  # A register that did not answer, or a visitor over the limit of questions, is the step's degraded face.
  defp capture_nip_checked(socket, outcome) do
    result =
      case outcome do
        {:found, _company} -> :found
        :not_found -> :not_found
        :unavailable -> :degraded
      end

    Analytics.capture_registration_nip_checked(%{result: result}, socket.assigns.visitor)
  end

  defp apply_outcome(socket, nip, {:found, company}) do
    activity = company.pkd && String.trim("#{company.pkd} #{company.pkd_name}")

    assign(socket,
      lookup: :found,
      # What the register says of the company's VAT is the answer to start from.
      vat_payer?: register_vat_payer(company),
      # As in the old sign-up: the name the app shows starts as the name without the legal form.
      display_name: CompanyCard.suggested_display_name(abbreviate_form(company.name)),
      company: %{
        nip: nip,
        name: abbreviate_form(company.name),
        address: company.address,
        vat_payer?: company.vat_payer?,
        activity: activity
      }
    )
  end

  defp apply_outcome(socket, _nip, outcome) when outcome in [:not_found, :unavailable],
    do: assign(socket, :lookup, outcome)

  defp apply_params(socket, params) do
    nip = CardData.format_nip(params["nip"] || socket.assigns.nip)
    changed? = Nip.normalize_digits(nip) != Nip.normalize_digits(socket.assigns.nip)

    socket
    |> assign(
      nip: nip,
      # The stamps belong to the company of the earlier NIP.
      stamped: if(changed?, do: [], else: socket.assigns.stamped),
      company_name: params["company_name"] || socket.assigns.company_name,
      display_name: params["display_name"] || socket.assigns.display_name,
      address: params["address"] || socket.assigns.address
    )
    |> apply_exemption(params)
    |> then(fn socket -> if changed?, do: look_up(socket), else: socket end)
  end

  # The kind of exemption and its legal basis come with the form; a kind the app does not know is left as it was.
  defp apply_exemption(socket, params) do
    type = params["vat_exemption_type"]

    type =
      if type in Enum.map(VatExemptionTypes.valid_types(), &Atom.to_string/1),
        do: type,
        else: socket.assigns.exemption_type

    edited? = not is_nil(params["vat_exemption_basis"] || params["vat_exemption_type"])

    assign(socket,
      exemption_type: type,
      exemption_basis: params["vat_exemption_basis"] || socket.assigns.exemption_basis,
      basis_error: if(edited?, do: nil, else: socket.assigns.basis_error)
    )
  end

  # A new NIP starts the step over; only a complete, correct one is looked up, and an answer
  # that arrives for an earlier NIP is dropped (see `handle_async/3`).
  defp look_up(socket) do
    digits = Nip.normalize_digits(socket.assigns.nip)
    ip = socket.assigns.client_ip
    socket = cancel_async(socket, :look_up)

    # Another NIP is another company: its VAT answers start over.
    reset =
      [
        lookup: :idle,
        company: nil,
        company_name: "",
        display_name: "",
        address: "",
        notice_open?: true,
        focus_name?: false
      ] ++ @vat_defaults

    cond do
      Nip.valid?(digits) ->
        socket
        |> assign(Keyword.put(reset, :lookup, :loading))
        |> start_async(:look_up, fn -> {digits, Registry.find(digits, ip)} end)

      byte_size(digits) == 10 ->
        Analytics.capture_registration_nip_checked(%{result: :invalid}, socket.assigns.visitor)
        assign(socket, reset)

      true ->
        assign(socket, reset)
    end
  end

  defp save_draft(socket) do
    assigns = socket.assigns
    attrs = draft_attrs(assigns)

    draft =
      case assigns.onboarding_draft do
        nil ->
          Core.start_onboarding_draft!(
            Map.merge(attrs, %{
              token: assigns.onboarding_draft_token,
              user_id: assigns.user.id
            })
          )

        draft ->
          Core.update_onboarding_draft!(draft, Map.put(attrs, :step, :company))
      end

    assign(socket, :onboarding_draft, draft)
  end

  defp draft_attrs(%{lookup: :found, company: company} = assigns), do: draft_attrs(assigns, company.name, company.address)

  defp draft_attrs(assigns),
    do: draft_attrs(assigns, abbreviate_form(String.trim(assigns.company_name)), String.trim(assigns.address))

  defp draft_attrs(assigns, name, address) do
    company = assigns.company
    exempt? = not assigns.vat_payer?

    %{
      nip: Nip.normalize_digits(assigns.nip),
      registry_snapshot: company && snapshot(company),
      name: name,
      display_name: String.trim(assigns.display_name),
      address: address,
      legal_form: legal_form(name),
      is_vat_payer: assigns.vat_payer?,
      vat_exemption_type: if(exempt?, do: String.to_existing_atom(assigns.exemption_type)),
      vat_exemption_basis:
        if(exempt? and assigns.exemption_type == "other",
          do: String.trim(assigns.exemption_basis)
        )
    }
  end

  defp snapshot(company) do
    %{
      "name" => company.name,
      "address" => company.address,
      "vat_payer" => company.vat_payer?,
      "activity" => company.activity
    }
  end

  # The registers do not name the legal form; it can be read only from the end of the name. Only the two kinds the
  # income tax tells apart are kept as the company's legal form; any other form (or several) stays in its name.
  defp legal_form(name) do
    {_base, form} = split_name(name)
    LegalForm.kind(form)
  end

  defp derive(socket) do
    assigns = socket.assigns
    digits = Nip.normalize_digits(assigns.nip)
    invalid? = byte_size(digits) == 10 and not Nip.valid?(digits)

    assign(socket,
      # Only a change after the first drawing animates (see `Reveal`).
      animate?: assigns.derived?,
      derived?: true,
      invalid_nip?: invalid?,
      card: card(assigns, digits),
      notice: notice_for(assigns, invalid?),
      can_continue?: can_continue?(assigns)
    )
  end

  defp card(%{lookup: lookup}, _digits) when lookup in [:idle, :loading], do: %{name: nil, legal_form: nil, rows: []}

  defp card(%{lookup: :found, company: company} = assigns, _digits) do
    {name, legal_form} = split_name(company.name)

    %{name: name, legal_form: legal_form, rows: company_rows(assigns, company.address)}
  end

  defp card(%{lookup: :corrected} = assigns, _digits) do
    {name, legal_form} = split_name(abbreviate_form(assigns.company_name))

    %{name: name, legal_form: legal_form, rows: company_rows(assigns, assigns.address)}
  end

  defp card(%{lookup: lookup} = assigns, digits) when lookup in [:not_found, :unavailable, :manual] do
    {name, legal_form} = split_name(abbreviate_form(assigns.company_name))

    %{
      name: name,
      legal_form: legal_form,
      rows:
        CardData.rows(
          NIP: CardData.format_nip(digits),
          Address: assigns.address,
          VAT: CardData.vat_label(assigns.vat_payer?)
        )
    }
  end

  # The VAT row shows the status as it is chosen on the form.
  defp company_rows(%{company: company} = assigns, address) do
    CardData.rows(
      NIP: CardData.format_nip(company.nip),
      Address: address,
      VAT: CardData.vat_label(assigns.vat_payer?)
    )
  end

  defp notice_for(%{lookup: :idle}, true) do
    %{
      kind: :error,
      body: pgettext("registration", "This NIP has a wrong check digit. Check whether it has a typo."),
      dismiss: true
    }
  end

  defp notice_for(%{lookup: :found, company: company}, _invalid?) do
    %{
      kind: :success,
      body:
        pgettext(
          "registration",
          "We found %{company} in the register. Check the details on the card next to it.",
          company: company.name
        ),
      action: true
    }
  end

  defp notice_for(%{lookup: :corrected, company: company}, _invalid?) do
    %{
      kind: :success,
      title: pgettext("registration", "We found %{company} in the register.", company: company.name),
      body:
        pgettext(
          "registration",
          "Fix below whatever is wrong. The card next to it changes along with the fields."
        )
    }
  end

  defp notice_for(%{lookup: :not_found}, _invalid?) do
    %{
      kind: :error,
      title: pgettext("registration", "We didn't find this NIP in the register."),
      body:
        pgettext(
          "registration",
          "Check whether it has a typo, or enter the company's details below."
        ),
      dismiss: true
    }
  end

  defp notice_for(%{lookup: :unavailable}, _invalid?) do
    %{
      kind: :info,
      title: pgettext("registration", "The register is not answering for now."),
      body: pgettext("registration", "Enter the company's details below or try again in a moment."),
      dismiss: true
    }
  end

  defp notice_for(_assigns, _invalid?), do: nil

  defp can_continue?(%{lookup: lookup}) when lookup in [:idle, :loading], do: false
  defp can_continue?(%{lookup: :found}), do: true
  defp can_continue?(assigns), do: present?(assigns.company_name) and present?(assigns.address)

  defp present?(value), do: String.trim(value) != ""

  defp manual?(lookup), do: lookup in @manual

  defp primary_label(:idle), do: pgettext("registration", "Next")
  defp primary_label(:loading), do: pgettext("registration", "Next")
  defp primary_label(_lookup), do: pgettext("registration", "This is my company")

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-company"
      current_user={assigns[:current_user]}
      bars={Navigation.bars(:company)}
      back={Navigation.previous_path(:company)}
      back_id="nip-back"
      back_patch
      card={@card}
      stamped={@stamped}
      register={@lookup in [:found, :corrected]}
      edit={@lookup == :found && "edytuj"}
    >
      <div class="flex flex-col gap-4">
        <h1 class="page-title">
          {pgettext("registration", "Enter your NIP. We'll find the rest.")}
        </h1>
        <p class="text-base/[22px] text-grey-700">
          {pgettext(
            "registration",
            "We'll fetch the name and address from the register. On the card you'll see right away what we found."
          )}
        </p>
      </div>

      <.form
        for={%{}}
        id="nip-form"
        phx-change="validate"
        phx-submit="dalej"
        class={["flex flex-col gap-6", !@animate? && "**:data-reveal:transition-none"]}
      >
        <div class="flex flex-col">
          <.onboarding_field
            id="nip"
            name="nip"
            label={pgettext("registration", "Company NIP")}
            value={@nip}
            type="text"
            inputmode="numeric"
            autocomplete="off"
            maxlength="13"
            placeholder={pgettext("registration", "e.g. 999 179 20 98")}
            invalid={@invalid_nip?}
            aria-describedby="nip-notices"
            aria-busy={to_string(@lookup == :loading)}
            phx-hook=".NipInput"
          />

          <div id="nip-notices" class="contents">
            <div id="nip-alert" role="alert" phx-hook=".SmoothHeight">
              <.reveal
                :if={@notice && @notice_open? && @notice.kind == :error}
                id="reveal-nip-notice"
                animate={@animate?}
              >
                <.notice
                  id="nip-notice"
                  kind={@notice.kind}
                  title={@notice[:title]}
                  body={@notice.body}
                  dismiss={@notice[:dismiss] && "zamknij-komunikat"}
                />
              </.reveal>
            </div>
            <div id="nip-status" role="status" phx-hook=".SmoothHeight">
              <.reveal
                :if={@notice && (@notice_open? or @notice[:action]) && @notice.kind != :error}
                id="reveal-nip-status"
                animate={@animate?}
              >
                <.notice
                  id="nip-notice-status"
                  kind={@notice.kind}
                  title={@notice[:title]}
                  body={@notice.body}
                  dismiss={@notice[:dismiss] && "zamknij-komunikat"}
                  action_label={@notice[:action] && pgettext("registration", "Edit")}
                  action_event="edytuj"
                />
              </.reveal>
            </div>
          </div>

          <.reveal
            :if={manual?(@lookup)}
            id="reveal-manual-fields"
            animate={@animate?}
            phx-mounted={@focus_name? && JS.focus(to: "#company-name")}
          >
            <div class="flex flex-col gap-4">
              <.onboarding_field
                id="company-name"
                name="company_name"
                label={pgettext("registration", "Company name")}
                value={@company_name}
                autocomplete="organization"
                maxlength="255"
              />
              <.onboarding_field
                :if={manual?(@lookup)}
                id="company-address"
                name="address"
                label={pgettext("registration", "Registered office address")}
                value={@address}
                autocomplete="street-address"
                maxlength="255"
              />
            </div>
          </.reveal>
          <%!-- The full name from the register stays on the invoices; this one is for the app (as in the old sign-up). --%>
          <.reveal
            :if={@lookup == :found or manual?(@lookup)}
            id="reveal-display-name"
            animate={@animate?}
          >
            <.onboarding_field
              id="company-display-name"
              name="display_name"
              label={gettext("Name in the app")}
              value={@display_name}
              hint={gettext("Invoices keep the full name from the register.")}
              autocomplete="off"
              maxlength="255"
            />
          </.reveal>
          <%!-- The VAT status, as in the old sign-up: what the register says is chosen, and an exempt company says the kind of exemption and, for another basis, its legal basis. --%>
          <.reveal :if={@lookup == :found or manual?(@lookup)} id="reveal-vat" animate={@animate?}>
            <.segmented
              id="vat"
              label="VAT"
              event="vat"
              selected={if @vat_payer?, do: "payer", else: "exempt"}
            >
              <:segment value="payer">{pgettext("registration", "Active VAT payer")}</:segment>
              <:segment value="exempt">{pgettext("registration", "Exempt from VAT")}</:segment>
            </.segmented>
          </.reveal>
          <.reveal
            :if={(@lookup == :found or manual?(@lookup)) and !@vat_payer?}
            id="reveal-vat-exemption"
            animate={@animate?}
          >
            <div class="flex flex-col gap-1.5">
              <label for="vat-exemption-type" class="text-sm/[1.35] text-grey-700">
                {gettext("VAT exemption")}
              </label>
              <.input
                id="vat-exemption-type"
                type="select"
                name="vat_exemption_type"
                value={@exemption_type}
                options={VatExemption.options()}
              />
            </div>
          </.reveal>
          <.reveal
            :if={
              (@lookup == :found or manual?(@lookup)) and !@vat_payer? and @exemption_type == "other"
            }
            id="reveal-vat-basis"
            animate={@animate?}
          >
            <.onboarding_field
              id="vat-exemption-basis"
              name="vat_exemption_basis"
              label={gettext("Legal basis for the VAT exemption")}
              value={@exemption_basis}
              maxlength="256"
              autocomplete="off"
              error={@basis_error}
            />
          </.reveal>
        </div>

        <p role="status" class="sr-only">
          {if @lookup == :loading, do: pgettext("registration", "Searching the register…")}
        </p>
        <.primary_button lookup={@lookup} can_continue?={@can_continue?} class="max-lg:hidden" />
      </.form>

      <:action>
        <.primary_button lookup={@lookup} can_continue?={@can_continue?} />
      </:action>
    </.step_page>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".SmoothHeight">
      // A notice that is replaced by another in place (found, then corrected) changes the height of its
      // container at once, and everything below it would jump. The height is carried from the old to
      // the new one instead, in the time of the blocks that open beside it.
      export default {
        beforeUpdate() {
          this.before = this.el.getBoundingClientRect().height;
        },
        updated() {
          const after = this.el.getBoundingClientRect().height;
          const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          if (reduced || !this.before || Math.abs(after - this.before) < 1) return;

          this.el.style.overflow = "hidden";
          const run = this.el.animate(
            [{ height: this.before + "px" }, { height: after + "px" }],
            { duration: 240, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
          );
          run.onfinish = run.oncancel = () => (this.el.style.overflow = "");
        },
      };
    </script>

    <script :type={Phoenix.LiveView.ColocatedHook} name=".NipInput">
      // Writes the NIP in groups, 999 179 20 98, as it is typed, and keeps the caret beside the
      // digit it was after. The server checks the digits; this only makes them easy to read.
      const GROUPS = [3, 3, 2, 2];

      function group(digits) {
        const parts = [];
        let from = 0;
        for (const size of GROUPS) {
          if (from >= digits.length) break;
          parts.push(digits.slice(from, from + size));
          from += size;
        }
        return parts.join(" ");
      }

      export default {
        mounted() {
          this.el.addEventListener("input", () => this.format());
          this.handleEvent("nip:fokus", () => this.el.focus());
        },
        format() {
          const input = this.el;
          const caret = input.selectionStart ?? input.value.length;
          const digitsBefore = input.value.slice(0, caret).replace(/\D/g, "").length;
          const formatted = group(input.value.replace(/\D/g, "").slice(0, 10));
          if (formatted === input.value) return;

          input.value = formatted;
          let position = 0;
          let seen = 0;
          while (position < formatted.length && seen < digitsBefore) {
            if (/\d/.test(formatted[position])) seen += 1;
            position += 1;
          }
          input.setSelectionRange(position, position);
        },
      };
    </script>
    """
  end

  attr :lookup, :atom, required: true
  attr :can_continue?, :boolean, required: true
  attr :class, :any, default: nil

  defp primary_button(assigns) do
    ~H"""
    <.button
      variant="special"
      type="submit"
      form="nip-form"
      disabled={!@can_continue?}
      aria-busy={to_string(@lookup == :loading)}
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {primary_label(@lookup)}
      <%!-- While the register answers: a proposal, Figma has no loading state. --%>
      <.figma_icon :if={@lookup == :loading} name="loading" class="size-5 motion-safe:animate-spin" />
      <.figma_icon :if={@lookup not in [:idle, :loading]} name="chevron_right" class="size-5" />
    </.button>
    """
  end
end
