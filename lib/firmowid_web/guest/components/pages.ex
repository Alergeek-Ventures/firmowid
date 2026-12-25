defmodule FirmowidWeb.Guest.Components.Pages do
  @moduledoc "The pages for people without an account: a pro forma of theirs and an e-invoice from its file."
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Invoicing.SalesInvoices.Components.SharedPage, only: [shared_page: 1]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidUI.Invoicing.Components.SalesInvoice
  alias FirmowidWeb.Guest.Utilities.Navigation, as: GuestNavigation
  alias Phoenix.LiveView.Rendered

  @doc "Said when the limit of PDFs is used up."
  @spec too_many_pdfs() :: String.t()
  def too_many_pdfs, do: gettext("Too many PDFs were made in the last hour. Try again later.")

  @doc "Said when the sent file is not an e-invoice."
  @spec not_an_e_invoice() :: String.t()
  def not_an_e_invoice,
    do: gettext("This is not an FA(3) e-invoice. Choose an XML file downloaded from KSeF, up to 300 KB.")

  @doc "Said when the e-invoice takes too long to show."
  @spec too_many_lines() :: String.t()
  def too_many_lines, do: gettext("This invoice has too many lines to show it here.")

  @doc "Said when the member's role does not let them issue invoices."
  @spec not_permitted(map()) :: String.t()
  def not_permitted(organization),
    do: gettext("You do not have permission to issue a pro forma in %{company}.", company: organization.name)

  @doc "Said when the company already has a pro forma with this number."
  @spec number_in_use() :: String.t()
  def number_in_use, do: gettext("The account already has a pro forma with this number.")

  attr :guest, :map, required: true
  attr :document, :map, required: true
  attr :token, :string, required: true
  attr :organization, :map, required: true
  attr :obstacle, :atom, required: true
  attr :unknown_account?, :boolean, required: true
  attr :error, :string, required: true

  @doc "The document of a pro forma, its PDF and what comes after the payment."
  @spec pro_forma(map()) :: Rendered.t()
  def pro_forma(assigns) do
    ~H"""
    <.page title={gettext("Pro forma %{number}", number: @guest.number)}>
      <main class="mx-auto flex w-full max-w-6xl flex-col gap-6 p-4 lg:flex-row lg:items-start lg:p-8">
        <section
          aria-label={gettext("Document")}
          class="order-2 min-w-0 flex-1 overflow-x-auto rounded-sm bg-white lg:order-1"
        >
          <SalesInvoice.sales_invoice
            sales_invoice={@document}
            show_vat={@guest.seller_is_vat_payer}
            firmowid_branding
          />
        </section>

        <aside class="order-1 flex flex-col gap-4 lg:order-2 lg:w-88 lg:shrink-0">
          <p :if={@error} role="alert" class="rounded-sm bg-white p-6 text-sm text-brick-700">
            {@error}
          </p>

          <div class="flex flex-col gap-4 rounded-sm bg-white p-6">
            <div>
              <h1 class="text-sm text-grey-700">
                {gettext("Pro forma %{number}", number: @guest.number)}
              </h1>
              <p class="text-2xl font-semibold text-grey-900">{@document.amount_due}</p>
              <p class="text-sm text-grey-700">
                {gettext("To be paid by %{date}",
                  date: Calendar.strftime(@document.due_date, "%d.%m.%Y")
                )}
              </p>
            </div>
            <.link
              kind="button"
              variant="outline"
              redirect={GuestNavigation.pro_forma_pdf_path(@token)}
            >
              <Lucideicons.download /> {gettext("Download PDF")}
            </.link>
            <p class="text-xs text-grey-700">
              {gettext(
                "The details come from the person who made this document. Firmowid does not check them. Before you pay, make sure the account number is the seller's."
              )}
            </p>
          </div>

          <div class="flex flex-col gap-4 rounded-sm bg-white p-6 text-sm text-grey-700">
            <h2 class="text-base font-semibold text-grey-900">
              {gettext("Is this your pro forma?")}
            </h2>
            <p>
              {gettext(
                "A pro forma is a request for payment, not an invoice. Once the client pays, issue an invoice, by the 15th day of the next month."
              )}
            </p>
            <p>
              {gettext(
                "Save it in your account, and Firmowid compares the bank transfers with it and proposes the invoice when the payment comes. You check it and issue it."
              )}
            </p>
            <.save
              token={@token}
              guest={@guest}
              organization={@organization}
              obstacle={@obstacle}
              unknown_account?={@unknown_account?}
            />
          </div>

          <p class="px-6 text-xs text-grey-700">
            {gettext(
              "We do not store this document. The link itself holds it, opens for %{days} days and shows it to anyone who has it.",
              days: GuestNavigation.valid_days()
            )}
          </p>
        </aside>
      </main>
    </.page>
    """
  end

  attr :token, :string, required: true
  attr :guest, :map, required: true

  attr :organization, :map,
    required: true,
    doc: "the signed-in member's company, nil on the page of the link"

  attr :obstacle, :atom, required: true, doc: "why the pro forma cannot be saved in this company"
  attr :unknown_account?, :boolean, required: true

  defp save(%{organization: nil} = assigns) do
    ~H"""
    <.link kind="button" variant="primary" accent="teal" redirect={GuestNavigation.keep_path(@token)}>
      {gettext("Save in Firmowid")}
    </.link>
    """
  end

  defp save(%{obstacle: nil} = assigns) do
    ~H"""
    <p :if={@unknown_account?} role="alert" class="text-brick-700">
      {gettext(
        "The account number %{account} is not among the bank accounts of %{company} in Firmowid. Save the pro forma only if this account is yours.",
        account: @guest.seller_account_number,
        company: @organization.name
      )}
    </p>
    <.form for={%{}} action={GuestNavigation.save_path()} class="flex flex-col">
      <.button type="submit" variant="primary" accent="teal">
        {gettext("Save in %{company}", company: @organization.name)}
      </.button>
    </.form>
    """
  end

  defp save(%{obstacle: :other_vat_status} = assigns) do
    ~H"""
    <p role="alert" class="text-brick-700">
      {gettext(
        "This pro forma and the settings of %{company} disagree on whether the company pays VAT. Ask the assistant for a corrected pro forma.",
        company: @organization.name
      )}
    </p>
    """
  end

  defp save(%{obstacle: :other_company} = assigns) do
    ~H"""
    <p role="alert" class="text-brick-700">
      {gettext(
        "The seller on this pro forma has the NIP %{nip}, and %{company} has another one. Switch to the seller's company and open the link again.",
        nip: @guest.seller_nip,
        company: @organization.name
      )}
    </p>
    """
  end

  attr :error, :string, required: true

  @doc "Where one picks the XML file of an e-invoice."
  @spec e_invoice(map()) :: Rendered.t()
  def e_invoice(assigns) do
    ~H"""
    <.page title={gettext("E-invoice preview")}>
      <main class="mx-auto flex w-full max-w-xl flex-col gap-6 p-4 lg:py-16">
        <div class="flex flex-col gap-2">
          <h1 class="text-2xl font-semibold text-grey-900">{gettext("E-invoice preview")}</h1>
          <p class="text-grey-700">
            {gettext(
              "Choose an XML file from KSeF and see it as a readable invoice in PDF. No account needed."
            )}
          </p>
        </div>
        <form
          action={GuestNavigation.e_invoice_path()}
          method="post"
          enctype="multipart/form-data"
          class="flex flex-col gap-4 rounded-sm bg-white p-6"
        >
          <label for="plik" class="text-sm font-medium text-grey-900">
            {gettext("XML file of the e-invoice")}
          </label>
          <input
            id="plik"
            type="file"
            name="plik"
            accept=".xml,text/xml,application/xml"
            required
            class="text-sm text-grey-700 file:mr-3 file:rounded-sm file:border file:border-solid file:border-grey-300 file:bg-white file:px-3 file:py-2 file:text-grey-900"
          />
          <p :if={@error} role="alert" class="text-sm text-brick-700">{@error}</p>
          <.button type="submit" variant="primary">{gettext("Show the invoice")}</.button>
        </form>
        <p class="text-xs text-grey-700">
          {gettext("We do not store the file or the invoice.")}
        </p>
      </main>
    </.page>
    """
  end

  @doc "Shown for a link that no longer opens and when no pro forma waits to be saved."
  @spec no_pro_forma(map()) :: Rendered.t()
  def no_pro_forma(assigns) do
    ~H"""
    <.page title={gettext("The pro forma cannot be opened")}>
      <main class="mx-auto w-full max-w-xl p-4 text-grey-700 lg:py-16">
        <h1 class="text-2xl font-semibold text-grey-900">
          {gettext("The pro forma cannot be opened")}
        </h1>
        <p class="mt-2">
          {gettext(
            "Open its link once more. If that does not help, the link was copied only in part or is older than %{days} days: ask the assistant for a new pro forma.",
            days: GuestNavigation.valid_days()
          )}
        </p>
      </main>
    </.page>
    """
  end

  attr :title, :string, required: true
  slot :inner_block, required: true

  defp page(assigns) do
    ~H"""
    <.shared_page title={@title} lang={Gettext.get_locale(Firmowid.Gettext)}>
      {render_slot(@inner_block)}
    </.shared_page>
    """
  end
end
