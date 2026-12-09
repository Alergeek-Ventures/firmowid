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
    <.legal_page>
      <h1>Kontakt</h1>
      <p>Masz pytanie o Firmowid, abonament albo współpracę? Napisz do nas.</p>

      <div class="not-prose mt-10 grid gap-6 sm:grid-cols-2">
        <section class="flex flex-col rounded-2xl border border-rust-200 bg-white p-6">
          <h2 class="text-sm font-bold tracking-[0.08em] text-grey-600 uppercase">
            Zespół Firmowida
          </h2>
          <a
            href="mailto:kontakt@firmowid.pl"
            class="mt-4 text-xl font-bold text-rust-700 underline-offset-4 hover:underline"
          >
            kontakt@firmowid.pl
          </a>
          <p class="mt-3 text-base/relaxed text-grey-700">
            Pytania o program, konto, abonament i współpracę.
          </p>
        </section>

        <section class="flex flex-col rounded-2xl border border-rust-200 bg-white p-6">
          <div class="flex items-center gap-4">
            <img
              src="/images/team-stanislaw-madej.webp"
              alt="Stanisław Madej"
              width="64"
              height="64"
              class="size-16 rounded-full object-cover"
            />
            <div>
              <h2 class="text-lg font-bold">Stanisław Madej</h2>
              <p class="text-sm text-grey-600">COO · Alergeek Ventures</p>
            </div>
          </div>
          <a
            href="mailto:stanislaw@firmowid.pl"
            class="mt-4 text-xl font-bold text-rust-700 underline-offset-4 hover:underline"
          >
            stanislaw@firmowid.pl
          </a>
          <p class="mt-3 text-base/relaxed text-grey-700">
            Napisz do mnie bezpośrednio, jeśli chcesz porozmawiać o wdrożeniu Firmowida w swojej firmie.
          </p>
        </section>
      </div>

      <h2>Firma</h2>
      <p>
        Firmowid tworzy {@legal_entity.name}, {@legal_entity.address}.
        <br />NIP {@legal_entity.nip} · KRS {@legal_entity.krs} · REGON {@legal_entity.regon}
      </p>
      <p>
        Sprawy dotyczące samej spółki:
        <a href={@company_contact_url} target="_blank" rel="noopener noreferrer">
          kontakt do Alergeek Ventures
        </a>
      </p>
    </.legal_page>
    """
  end
end
