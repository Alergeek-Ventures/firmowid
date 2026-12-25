defmodule FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceReview do
  @moduledoc "Shared final review of invoice numbering, notes and delivery options."
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  alias Firmowid.Invoicing.SalesInvoice.EmailRecipientEligibility
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Ksef.Obligation
  alias Firmowid.Taxes.VatExemptionLimit
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceParties
  alias FirmowidWeb.Invoicing.SalesInvoices.Components.OutsideKsefConfirmation

  @doc """
  Tells whether the invoice can be emailed to the counterparty, for the `counterparty_check`
  attribute: `valid` enables the email checkbox, `tooltip` says why it is disabled.
  """
  @spec counterparty_check(String.t() | nil, Firmowid.Scope.t()) :: %{
          valid: boolean(),
          tooltip: String.t() | nil
        }
  def counterparty_check(counterparty_id, scope) do
    case EmailRecipientEligibility.fetch_valid_counterparty_email(counterparty_id, scope) do
      {:ok, _email} ->
        %{valid: true, tooltip: nil}

      {:error, reason, _email} ->
        %{valid: false, tooltip: Gettext.gettext(Firmowid.Gettext, reason)}
    end
  end

  @doc """
  The third parties as an invoice's input takes them, each e-mailed or not as the review's
  `toggle_party_emails` event says: an unchecked checkbox sends no value.
  """
  @spec party_email_choices([map()], map()) :: [map()]
  def party_email_choices(parties, params) do
    chosen = params["parties"] || %{}

    parties
    |> Enum.with_index()
    |> Enum.map(fn {party, index} ->
      party
      |> Map.take(ThirdPartyInput.fields())
      |> Map.put(:send_email, chosen[Integer.to_string(index)] == "true")
    end)
  end

  attr :invoice, :map, required: true
  attr :preview_invoice, :map, required: true
  attr :invoice_number, :string, required: true
  attr :invoice_warnings, :list, required: true
  attr :invoice_number_errors, :list, default: []
  attr :series_suggestions, :list, required: true
  attr :organization, :map, required: true
  attr :logo_url, :any, required: true
  attr :counterparty_check, :map, required: true

  attr :exemption_limit, :map,
    default: nil,
    doc: "`VatExemptionLimit.after_invoice/3` of the invoice"

  attr :should_send_emails, :boolean, required: true
  attr :ksef_connected?, :boolean, required: true

  attr :third_parties, :list,
    default: [],
    doc: "the wizard draft's third parties, to say who gets the invoice and to choose whom to e-mail it"

  slot :back, required: true
  slot :header, required: true

  @doc "Renders the final review shared by the creator and saved invoice drafts."
  @spec invoice_review(map()) :: Phoenix.LiveView.Rendered.t()
  def invoice_review(assigns) do
    obligation =
      assigns.preview_invoice
      |> Map.put(:third_parties, assigns.third_parties)
      |> Obligation.of_invoice()

    assigns =
      assign(assigns,
        obligation: obligation,
        outside_ksef?: Obligation.outside_ksef_allowed?(obligation),
        numbered?: String.trim(assigns.invoice_number) != ""
      )

    ~H"""
    <div id="invoice-review" class="relative mx-auto my-4 flex w-full max-w-6xl flex-1 flex-col">
      {render_slot(@back)}
      <div class="px-9">
        {render_slot(@header)}
        <div class="mbs-8 flex gap-6">
          <div class="max-w-[650px] flex-1">
            <div class="overflow-clip rounded-lg border border-grey-200 bg-white shadow-sm">
              <FirmowidUI.Invoicing.Components.SalesInvoice.sales_invoice
                sales_invoice={@preview_invoice}
                reference_invoice={Map.get(@preview_invoice, :reference_invoice)}
                show_vat={@organization.is_vat_payer}
                logo_url={@logo_url}
                firmowid_branding={Firmowid.Invoicing.firmowid_branding?(@organization)}
              />
            </div>
          </div>

          <div class="space-y-6">
            <h2 class="mbe-4 text-lg font-medium text-grey-700">{gettext("Invoice details")}</h2>
            <FirmowidUI.Invoicing.Components.InvoiceNumber.invoice_number
              invoice_number={@invoice_number}
              next_numbers={@series_suggestions}
              warnings={@invoice_warnings}
              errors={@invoice_number_errors}
              submit_event={
                if @ksef_connected? and not @outside_ksef?,
                  do: "send_to_ksef",
                  else: "update_invoice_number"
              }
            />

            <.live_component
              module={FirmowidWeb.Invoicing.SalesInvoices.Components.EuVatCheck}
              id="eu-vat-check"
              invoice={@preview_invoice}
            />

            <.live_component
              module={FirmowidWeb.Invoicing.SalesInvoices.Components.NipCheck}
              id="nip-check"
              invoice={@preview_invoice}
            />

            <.alert
              :if={@exemption_limit}
              id="exemption-limit"
              tone={if @exemption_limit.exceeded?, do: "danger", else: "neutral"}
            >
              {exemption_limit_text(@exemption_limit)}
            </.alert>

            <FirmowidUI.Invoicing.Components.InvoiceNotes.invoice_notes
              invoice_note={@invoice.invoice_note}
              internal_note={@invoice.internal_note}
              ksef?={not @outside_ksef?}
            />

            <InvoiceParties.recipients
              :if={@third_parties != [] and not @outside_ksef?}
              buyer={@invoice.buyer_display_name_label}
              parties={@third_parties}
              class="rounded-lg bg-grey-200/60 p-4"
            />

            <form id="invoice-email-form" phx-change="toggle_should_send_emails">
              <label
                class="flex items-center gap-3 text-sm font-medium text-grey-700"
                title={@counterparty_check.tooltip}
              >
                <input
                  type="checkbox"
                  name="should_send_emails"
                  value="true"
                  checked={@should_send_emails}
                  disabled={!@counterparty_check.valid}
                  class="size-4 rounded border-grey-300 text-teal-600 focus:ring-teal-500 disabled:cursor-not-allowed disabled:opacity-60"
                />
                <span>
                  {if @outside_ksef?,
                    do: gettext("Email the invoice to the counterparty once it is issued"),
                    else:
                      gettext("Email the invoice to the counterparty after receiving the KSeF number")}
                </span>
              </label>
            </form>

            <%!-- Each third party is e-mailed or not on its own, whether or not the buyer is; one
            without an address cannot be. --%>
            <form
              :if={@third_parties != []}
              id="invoice-party-emails-form"
              phx-change="toggle_party_emails"
              class="flex flex-col gap-2 ps-7"
            >
              <p class="text-sm text-grey-600">{gettext("E-mail it to the third parties too:")}</p>
              <label
                :for={{party, index} <- Enum.with_index(@third_parties)}
                class="flex items-center gap-3 text-sm font-medium text-grey-700"
              >
                <input
                  type="checkbox"
                  name={"parties[#{index}]"}
                  value="true"
                  checked={party.send_email == true and party.email not in [nil, ""]}
                  disabled={party.email in [nil, ""]}
                  class="size-4 rounded border-grey-300 text-teal-600 focus:ring-teal-500 disabled:cursor-not-allowed disabled:opacity-60"
                />
                <span>
                  {InvoiceParties.party_name(party)}
                  <span class="font-normal text-grey-600">
                    ({InvoiceParties.role_label(party)}, {party.email || gettext("no e-mail address")})
                  </span>
                </span>
              </label>
            </form>

            <div class="space-y-3 pbs-4">
              <p :if={@outside_ksef?} id="outside-ksef-hint" class="text-sm text-grey-600">
                {gettext("Invoices issued to consumers do not have to be sent to KSeF.")}
              </p>
              <.button
                :if={@outside_ksef?}
                id="issue-outside-ksef-button"
                type="button"
                phx-click={show_modal("outside-ksef-confirmation")}
                class="h-11 w-full"
                disabled={not @numbered?}
                variant="primary"
                accent="teal"
              >
                {gettext("Issue outside KSeF")}
              </.button>
              <div class="flex flex-row gap-4">
                <.button
                  type="button"
                  phx-click="save_as_draft"
                  phx-disable-with={pgettext("sales invoice button", "Saving...")}
                  class="h-11 w-full"
                  variant="tertiary"
                >
                  {gettext("Save draft")}
                </.button>
                <.button
                  id="confirm-invoice-button"
                  type="button"
                  phx-click="send_to_ksef"
                  phx-disable-with={gettext("Sending...")}
                  class="h-11 w-full"
                  disabled={not @ksef_connected? or not @numbered?}
                  title={
                    if @outside_ksef? and not @ksef_connected?,
                      do: gettext("Connect KSeF before issuing the invoice.")
                  }
                  variant={if @outside_ksef?, do: "tertiary", else: "primary"}
                  accent="teal"
                >
                  {gettext("Issue in KSeF")}
                </.button>
              </div>
            </div>
            <p :if={@obligation == :unknown} id="unclear-buyer-notice" class="text-sm text-grey-600">
              {Gettext.gettext(Firmowid.Gettext, Obligation.refusal(:unknown))}
            </p>
            <p
              :if={not @ksef_connected? and not @outside_ksef?}
              id="ksef-required-notice"
              role="status"
              class="text-sm text-grey-600"
            >
              {gettext("Issuing an invoice requires a KSeF connection. You can save it as a draft.")}
            </p>
          </div>
        </div>
      </div>
      <OutsideKsefConfirmation.confirmation
        :if={@outside_ksef?}
        number={@invoice_number}
        buyer={@preview_invoice.buyer_display_name_label}
      >
        <:confirm>
          <.button
            id="confirm-outside-ksef-button"
            type="button"
            phx-click={
              JS.exec("data-cancel", to: "#outside-ksef-confirmation")
              |> JS.push("issue_outside_ksef")
            }
            variant="special"
            size="small"
          >
            {gettext("Issue outside KSeF")}
          </.button>
        </:confirm>
      </OutsideKsefConfirmation.confirmation>
    </div>
    """
  end

  defp exemption_limit_text(%{year: year, total: total} = exemption_limit) do
    total = :PLN |> Money.new(total) |> Money.to_string!()
    limit = :PLN |> Money.new(VatExemptionLimit.limit()) |> Money.to_string!(fractional_digits: 0)

    cond do
      not exemption_limit.exceeded? ->
        gettext(
          "After this invoice, domestic sales in %{year} will be %{total} of the %{limit} VAT exemption limit, according to the invoices in Firmowid. If the company started this year, the limit is lower.",
          year: year,
          total: total,
          limit: limit
        )

      exemption_limit.unlinked_deduction? ->
        gettext(
          "With this invoice, domestic sales in %{year} may be %{total}, above the %{limit} VAT exemption limit. If a deduction on an invoice settles an earlier advance invoice, the sales are lower. Check this before issuing.",
          year: year,
          total: total,
          limit: limit
        )

      true ->
        gettext(
          "With this invoice, domestic sales in %{year} will be %{total}, above the %{limit} limit. The VAT exemption ends from the sale that exceeded the limit.",
          year: year,
          total: total,
          limit: limit
        )
    end
  end
end
