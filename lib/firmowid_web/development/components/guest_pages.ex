defmodule FirmowidWeb.Development.Components.GuestPages do
  @moduledoc "Development-only pages of `FirmowidWeb.Development.Controllers.Guest`, in Polish only."
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Invoicing.SalesInvoices.Components.SharedPage, only: [shared_page: 1]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidUI.Invoicing.Components.SalesInvoice
  alias FirmowidWeb.Development.Utilities.GuestLinks
  alias Phoenix.LiveView.Rendered

  @doc "The document of a pro forma, its PDF and what comes after the payment."
  @spec pro_forma(map()) :: Rendered.t()
  def pro_forma(assigns) do
    ~H"""
    <.shared_page title={"Pro forma #{@guest.number}"}>
      <main class="mx-auto flex w-full max-w-6xl flex-col gap-6 p-4 lg:flex-row lg:items-start lg:p-8">
        <section
          aria-label="Dokument"
          class="order-2 min-w-0 flex-1 overflow-x-auto rounded-sm bg-white lg:order-1"
        >
          <SalesInvoice.sales_invoice
            sales_invoice={@document}
            show_vat={@guest.seller_is_vat_payer}
            firmowid_branding
          />
        </section>

        <aside class="order-1 flex flex-col gap-4 lg:order-2 lg:w-88 lg:shrink-0">
          <div class="flex flex-col gap-4 rounded-sm bg-white p-6">
            <div>
              <h1 class="text-sm text-grey-700">Pro forma {@guest.number}</h1>
              <p class="text-2xl font-semibold text-grey-900">{@document.amount_due}</p>
              <p class="text-sm text-grey-700">
                Do zapłaty do {Calendar.strftime(@document.due_date, "%d.%m.%Y")}
              </p>
            </div>
            <.link
              kind="button"
              variant="outline"
              redirect={GuestLinks.pro_forma_path(@token) <> "/pdf"}
              download
            >
              <Lucideicons.download /> Pobierz PDF
            </.link>
          </div>

          <div class="flex flex-col gap-4 rounded-sm bg-white p-6 text-sm text-grey-700">
            <h2 class="text-base font-semibold text-grey-900">Gdy klient zapłaci</h2>
            <p>
              Pro forma to prośba o zapłatę, nie faktura. Po wpłacie trzeba wystawić fakturę VAT w KSeF,
              najpóźniej 15. dnia następnego miesiąca.
            </p>
            <p>
              Zapisz ją na koncie, a Firmowid porówna przelewy z banku z tą pro formą i zaproponuje
              fakturę, gdy wpłata przyjdzie. Sprawdzasz ją i wystawiasz.
            </p>
            <p :if={@error} role="alert" class="text-brick-700">{@error}</p>
            <.save token={@token} guest={@guest} organization={@organization} />
          </div>

          <p class="px-6 text-xs text-grey-700">
            Nie przechowujemy tego dokumentu. Jest zapisany w samym linku, który działa {GuestLinks.valid_days()} dni
            i otwiera go każdy, kto go ma.
          </p>
        </aside>
      </main>
    </.shared_page>
    """
  end

  attr :token, :string, required: true
  attr :guest, :map, required: true

  attr :organization, :map,
    required: true,
    doc: "the signed-in member's company, nil before signing in"

  defp save(%{organization: nil} = assigns) do
    ~H"""
    <.link
      kind="button"
      variant="primary"
      accent="teal"
      redirect={GuestLinks.pro_forma_path(@token) <> "/zapisz"}
    >
      Zapisz w Firmowidzie
    </.link>
    """
  end

  defp save(%{organization: %{nip: nip}, guest: %{seller_nip: nip}} = assigns) do
    ~H"""
    <.form for={%{}} action={GuestLinks.pro_forma_path(@token) <> "/zapisz"} class="flex flex-col">
      <.button type="submit" variant="primary" accent="teal">Zapisz w {@organization.name}</.button>
    </.form>
    """
  end

  defp save(assigns) do
    ~H"""
    <p role="alert" class="text-brick-700">
      Sprzedawca na tej pro formie ma NIP {@guest.seller_nip}, a {@organization.name} ma inny. Przełącz się
      na firmę sprzedawcy i otwórz link jeszcze raz.
    </p>
    """
  end

  attr :error, :string, required: true

  @doc "Where one picks the XML file of an e-invoice."
  @spec e_invoice(map()) :: Rendered.t()
  def e_invoice(assigns) do
    ~H"""
    <.shared_page title="Podgląd e-faktury">
      <main class="mx-auto flex w-full max-w-xl flex-col gap-6 p-4 lg:py-16">
        <div class="flex flex-col gap-2">
          <h1 class="text-2xl font-semibold text-grey-900">Podgląd e-faktury</h1>
          <p class="text-grey-700">
            Wybierz plik XML z KSeF, a pokażemy go jako czytelną fakturę w PDF. Bez konta.
          </p>
        </div>
        <form
          action={GuestLinks.e_invoice_path()}
          method="post"
          enctype="multipart/form-data"
          class="flex flex-col gap-4 rounded-sm bg-white p-6"
        >
          <label for="plik" class="text-sm font-medium text-grey-900">Plik XML e-faktury</label>
          <input
            id="plik"
            type="file"
            name="plik"
            accept=".xml,text/xml,application/xml"
            required
            class="text-sm text-grey-700 file:mr-3 file:rounded-sm file:border file:border-solid file:border-grey-300 file:bg-white file:px-3 file:py-2 file:text-grey-900"
          />
          <p :if={@error} role="alert" class="text-sm text-brick-700">{@error}</p>
          <.button type="submit" variant="primary">Pokaż fakturę</.button>
        </form>
        <p class="text-xs text-grey-700">Nie przechowujemy pliku ani faktury.</p>
      </main>
    </.shared_page>
    """
  end

  @doc "Shown for a link that no longer opens."
  @spec expired(map()) :: Rendered.t()
  def expired(assigns) do
    ~H"""
    <.shared_page title="Link nie działa">
      <main class="mx-auto w-full max-w-xl p-4 text-grey-700 lg:py-16">
        <h1 class="text-2xl font-semibold text-grey-900">Ten link nie działa</h1>
        <p class="mt-2">
          Wygasł po {GuestLinks.valid_days()} dniach albo skopiował się tylko w części. Poproś asystenta o nową pro formę.
        </p>
      </main>
    </.shared_page>
    """
  end
end
