defmodule FirmowidWeb.Landing.Views.Contact do
  @moduledoc """
  Public contact page (`/kontakt`): the Firmowid mailbox, a direct line to
  Stanisław and the company behind Firmowid, with a link to its own contact page.

  The page is Polish only, like the guides, so its texts are not in Gettext.
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Landing.Components.LegalPage, only: [legal_page: 1]

  @legal_entity Application.compile_env!(:firmowid, :legal_entity)
  @company_contact_url "https://alergeek.ventures/contact-details"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Kontakt · Firmowid",
       meta_description:
         "Napisz do zespołu Firmowida na kontakt@firmowid.pl albo bezpośrednio do Stanisława Madeja. Firmowid tworzy Alergeek Ventures sp. z o.o.",
       public_marketing?: true,
       legal_entity: @legal_entity,
       company_contact_url: @company_contact_url
     ), layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.legal_page class="mx-auto w-[min(1140px,calc(100%-32px))] pt-28 pb-20 lg:pt-36 lg:pb-28">
      <div class="grid items-start gap-12 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,0.9fr)] lg:gap-16">
        <div>
          <p class="text-[13px] font-semibold tracking-[.08em] text-rust-700 uppercase">Kontakt</p>
          <h1 class="mt-3 text-[clamp(36px,4.6vw,58px)] leading-[1.05] font-bold tracking-[-0.035em] text-balance">
            Napisz do nas. Odpowie ktoś, kto robi Firmowida.
          </h1>
          <p class="mt-6 max-w-[46ch] text-[clamp(17px,1.5vw,19px)] leading-normal text-pretty text-grey-700">
            Pytania o program, konto, abonament albo współpracę. Za Firmowidem stoją dwie osoby z Krakowa, więc wiadomość nie trafia do call center.
          </p>

          <div class="mt-10 rotate-[-0.6deg] rounded-[4px] bg-white p-6 shadow-[0_1px_0_var(--color-grey-200),0_30px_60px_-30px_rgba(87,54,35,.45)] sm:p-8">
            <p class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">
              Zespół Firmowida
            </p>
            <a
              href="mailto:kontakt@firmowid.pl"
              class="mt-3 block text-[clamp(26px,3.4vw,40px)] leading-tight font-bold tracking-[-0.02em] break-all text-[#0f0f0f] transition hover:text-rust-700"
            >
              kontakt@firmowid.pl
            </a>
            <div class="mt-6 flex flex-wrap gap-3">
              <a
                href="mailto:kontakt@firmowid.pl"
                class="inline-flex min-h-12 items-center rounded-[4px] bg-[#0f0f0f] px-6 font-medium text-white transition hover:-translate-y-0.5 hover:bg-rust-700"
              >
                Napisz wiadomość
              </a>
              <button
                id="copy-contact-email"
                type="button"
                phx-hook="CopyToClipboard"
                data-copy-text="kontakt@firmowid.pl"
                class="inline-flex min-h-12 cursor-pointer items-center rounded-[4px] border border-[#0f0f0f]/25 px-6 font-medium transition hover:-translate-y-0.5 hover:border-rust-700 hover:text-rust-700"
              >
                <span data-copy-label>Skopiuj adres</span>
                <span data-copy-done class="hidden">Skopiowano</span>
              </button>
            </div>
          </div>
        </div>

        <article class="rounded-2xl bg-white p-5 lg:p-6">
          <div class="relative aspect-4/3 overflow-hidden rounded-lg bg-teal-600">
            <img
              src="/images/team-stanislaw-madej.webp"
              alt="Stanisław Madej"
              width="832"
              height="1248"
              decoding="async"
              class="absolute top-[-18%] left-[10%] h-auto w-[80%] max-w-none"
            />
          </div>
          <h2 class="mt-6 text-2xl font-bold">Stanisław Madej</h2>
          <p class="mt-1 text-xs font-bold tracking-[0.08em] text-(--landing-accent) uppercase">
            COO · Alergeek Ventures
          </p>
          <p class="mt-4 text-base/relaxed text-grey-700">
            Chcesz porozmawiać o wdrożeniu Firmowida w swojej firmie? Napisz do mnie bezpośrednio.
          </p>
          <a
            href="mailto:stanislaw@firmowid.pl"
            class="mt-5 inline-flex items-center gap-2 text-lg font-bold text-rust-700 underline-offset-4 hover:underline"
          >
            stanislaw@firmowid.pl <span aria-hidden="true">→</span>
          </a>
        </article>
      </div>

      <section class="mt-20 grid gap-8 border-t border-(--landing-line) pt-12 lg:mt-28 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,0.9fr)] lg:gap-16">
        <div class="flex items-start gap-4">
          <img
            src="/images/landing/alergeek-ventures.png"
            alt="Logo Alergeek Ventures"
            width="56"
            height="56"
            class="size-14 shrink-0 rounded-xl bg-[#0f0f0f] p-2.5"
          />
          <div>
            <h2 class="text-2xl font-bold tracking-[-0.02em]">Firmowid tworzy Alergeek Ventures</h2>
            <p class="mt-3 max-w-[46ch] text-base/relaxed text-grey-700">
              W sprawach samej spółki skorzystaj z danych kontaktowych na stronie Alergeek Ventures.
            </p>
            <a
              href={@company_contact_url}
              target="_blank"
              rel="noopener noreferrer"
              class="mt-4 inline-flex items-center gap-2 font-medium text-rust-700 underline-offset-4 hover:underline"
            >
              Kontakt do Alergeek Ventures <span aria-hidden="true">↗</span>
            </a>
          </div>
        </div>

        <dl class="grid grid-cols-2 gap-x-6 gap-y-5 rounded-2xl bg-white p-6 text-sm">
          <div class="col-span-2">
            <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">
              Spółka
            </dt>
            <dd class="mt-1 font-medium">{@legal_entity.name}</dd>
          </div>
          <div class="col-span-2">
            <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">Adres</dt>
            <dd class="mt-1 font-medium">{@legal_entity.address}</dd>
          </div>
          <div>
            <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">NIP</dt>
            <dd class="mt-1 font-medium tabular-nums">{@legal_entity.nip}</dd>
          </div>
          <div>
            <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">KRS</dt>
            <dd class="mt-1 font-medium tabular-nums">{@legal_entity.krs}</dd>
          </div>
          <div>
            <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">REGON</dt>
            <dd class="mt-1 font-medium tabular-nums">{@legal_entity.regon}</dd>
          </div>
        </dl>
      </section>
    </.legal_page>
    """
  end
end
