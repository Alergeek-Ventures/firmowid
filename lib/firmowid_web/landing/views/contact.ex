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
  @letter_href "mailto:kontakt@firmowid.pl?" <>
                 URI.encode_query(%{"subject" => "Pytanie o Firmowid"}, :rfc3986)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Kontakt · Firmowid",
       meta_description:
         "Napisz do zespołu Firmowida na kontakt@firmowid.pl albo bezpośrednio do Stanisława Madeja. Firmowid tworzy Alergeek Ventures sp. z o.o.",
       public_marketing?: true,
       legal_entity: @legal_entity,
       company_contact_url: @company_contact_url,
       letter_href: @letter_href
     ), layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.legal_page class="overflow-x-clip">
      <section class="mx-auto w-[min(1140px,calc(100%-32px))] pt-28 text-center lg:pt-36">
        <p class="font-['Nothing_You_Could_Do',cursive] text-3xl leading-none text-rust-500 lg:text-[2rem]">
          Napisz do nas!
        </p>
        <h1 class="mt-5 text-[42px] leading-[1.1] font-bold tracking-[-0.125rem] text-balance lg:text-[4.5rem] lg:leading-[1.02]">
          Masz pytanie o Firmowid?<br />
          <span class="relative isolate inline-block after:absolute after:-right-4 after:-bottom-1 after:-left-1 after:-z-1 after:h-5 after:bg-[url('/images/landing/decorations/hero-underline.svg')] after:bg-size-[100%_100%] after:bg-center after:bg-no-repeat after:content-['']">
            Odpowiemy sami.
          </span>
        </h1>
        <p class="mx-auto mt-7 max-w-140 text-h5/6.75 text-grey-700 lg:text-lg/7">
          Za Firmowidem stoją dwie osoby z Krakowa. Pytania o program, konto, abonament albo współpracę czytamy sami, bez call center i bez formularzy.
        </p>
      </section>

      <section class="mx-auto mt-16 grid w-[min(1140px,calc(100%-32px))] items-center gap-16 lg:mt-24 lg:grid-cols-[minmax(0,1fr)_278px] lg:gap-20">
        <div class="relative">
          <div
            aria-hidden="true"
            class="absolute inset-0 translate-3 rotate-[1.5deg] rounded-[4px] bg-rust-100"
          >
          </div>
          <div class="relative rotate-[-0.8deg] rounded-[4px] bg-white px-6 py-7 shadow-[0_1px_0_var(--color-grey-200),0_30px_60px_-30px_rgba(87,54,35,.45)] sm:p-10">
            <div class="flex items-center justify-between gap-4 border-b border-dashed border-grey-300 pb-5">
              <p class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">
                Nowa wiadomość
              </p>
              <span class="-rotate-3 font-['Nothing_You_Could_Do',cursive] text-xl text-rust-500">
                bez formularzy
              </span>
            </div>

            <dl class="divide-y divide-grey-200 text-base">
              <div class="flex flex-wrap items-baseline gap-x-4 gap-y-1 py-4">
                <dt class="w-16 shrink-0 text-grey-600">Do</dt>
                <dd class="min-w-0">
                  <a
                    href={@letter_href}
                    class="text-[clamp(24px,3.2vw,38px)] leading-tight font-bold tracking-[-0.02em] break-all text-[#0f0f0f] transition hover:text-rust-700"
                  >
                    kontakt@firmowid.pl
                  </a>
                </dd>
              </div>
              <div class="flex flex-wrap items-baseline gap-x-4 gap-y-1 py-4">
                <dt class="w-16 shrink-0 text-grey-600">Temat</dt>
                <dd>Pytanie o Firmowid</dd>
              </div>
              <div class="flex flex-wrap items-baseline gap-x-4 gap-y-1 py-4">
                <dt class="w-16 shrink-0 text-grey-600">Treść</dt>
                <dd class="min-w-0 flex-1 text-grey-700">
                  Program, konto, abonament, współpraca albo pomysł na funkcję. Pisz, jak Ci wygodnie.
                </dd>
              </div>
            </dl>

            <div class="mt-6 flex flex-wrap gap-3">
              <a
                href={@letter_href}
                class="inline-flex min-h-14 items-center gap-2 rounded-[4px] bg-rust-500 px-7 text-lg font-medium text-[#0f0f0f] transition hover:-translate-y-0.5 hover:bg-rust-400"
              >
                Wyślij wiadomość <.icon name="hero-paper-airplane" class="size-5 -rotate-12" />
              </a>
              <button
                id="copy-contact-email"
                type="button"
                phx-hook="CopyToClipboard"
                data-copy-text="kontakt@firmowid.pl"
                class="inline-flex min-h-14 cursor-pointer items-center rounded-[4px] border border-[#0f0f0f]/25 px-7 text-lg font-medium transition hover:-translate-y-0.5 hover:border-rust-700 hover:text-rust-700"
              >
                <span data-copy-label>Skopiuj adres</span>
                <span data-copy-done class="hidden">Skopiowano</span>
              </button>
            </div>
          </div>
        </div>

        <div class="relative mx-auto w-full max-w-[278px]">
          <p
            aria-hidden="true"
            class="absolute -top-11 left-0 z-20 -rotate-6 font-['Nothing_You_Could_Do',cursive] text-2xl whitespace-nowrap text-rust-500 lg:-left-10"
          >
            albo prosto do mnie
          </p>
          <article class="relative rounded-2xl bg-white p-5 max-lg:border max-lg:border-[#e3b79b] lg:h-[559px] lg:w-[278px] lg:p-6 lg:after:pointer-events-none lg:after:absolute lg:after:inset-0 lg:after:z-10 lg:after:bg-[url('/images/landing/frames/team-card.svg')] lg:after:bg-center lg:after:bg-no-repeat lg:after:content-['']">
            <div class="relative aspect-square overflow-hidden rounded-lg bg-teal-600">
              <img
                src="/images/team-stanislaw-madej.webp"
                alt="Stanisław Madej"
                width="832"
                height="1248"
                decoding="async"
                class="absolute top-[-12%] left-[-26%] h-auto w-[153%] max-w-none"
              />
            </div>
            <h2 class="mt-6 mb-1.5 text-lg font-bold">Stanisław Madej</h2>
            <p class="text-xs font-bold tracking-[0.08em] text-(--landing-accent) uppercase">
              COO · Alergeek Ventures
            </p>
            <p class="mt-4 text-sm/[1.55] text-grey-700">
              Wcześniej analityka danych w Accenture, PwC i Orange. Chętnie porozmawiam o wdrożeniu Firmowida w Twojej firmie.
            </p>
            <a
              href="mailto:stanislaw@firmowid.pl"
              class="relative z-20 mt-5 inline-flex items-center gap-1.5 text-base font-bold text-rust-700 underline-offset-4 hover:underline"
            >
              stanislaw@firmowid.pl <span aria-hidden="true">→</span>
            </a>
          </article>
        </div>
      </section>

      <section class="mx-auto mt-24 w-[min(1140px,calc(100%-32px))] bg-[url('/images/landing/decorations/feature-separator.svg')] bg-size-[100%_--spacing(0.5)] bg-top bg-no-repeat pt-14 pb-20 lg:mt-32 lg:pb-28">
        <div class="grid gap-10 lg:grid-cols-2 lg:gap-20">
          <div>
            <p class="text-[13px] font-semibold tracking-[.08em] text-rust-700 uppercase">
              Kto za tym stoi
            </p>
            <div class="mt-5 flex items-start gap-4">
              <span class="grid size-14 shrink-0 place-items-center rounded-xl bg-[#0f0f0f] p-2.5">
                <img
                  src="/images/landing/alergeek-ventures.png"
                  alt="Logo Alergeek Ventures"
                  width="44"
                  height="44"
                />
              </span>
              <div>
                <h2 class="text-2xl font-bold tracking-[-0.02em] lg:text-[28px]">
                  Firmowid tworzy Alergeek Ventures
                </h2>
                <p class="mt-3 max-w-[46ch] text-base/relaxed text-grey-700">
                  Alergeek Ventures pracowało ze startupami takimi jak Legora, Lovable i Scape. Firmowida używamy u siebie codziennie.
                </p>
                <a
                  href={@company_contact_url}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="mt-4 inline-flex items-center gap-2 font-medium text-[#0f0f0f] underline decoration-rust-400 underline-offset-4 hover:text-rust-700"
                >
                  Kontakt do Alergeek Ventures <span aria-hidden="true">↗</span>
                </a>
              </div>
            </div>
          </div>

          <dl class="grid grid-cols-3 gap-6 self-start rounded-[4px] border border-(--landing-line) bg-white p-6 text-sm lg:p-8">
            <div class="col-span-3">
              <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">
                Spółka
              </dt>
              <dd class="mt-1 text-base font-medium">{@legal_entity.name}</dd>
            </div>
            <div class="col-span-3">
              <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">
                Adres
              </dt>
              <dd class="mt-1 text-base font-medium">{@legal_entity.address}</dd>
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
              <dt class="text-caps-sm font-semibold tracking-[.08em] text-grey-600 uppercase">
                REGON
              </dt>
              <dd class="mt-1 font-medium tabular-nums">{@legal_entity.regon}</dd>
            </div>
          </dl>
        </div>
      </section>
    </.legal_page>
    """
  end
end
