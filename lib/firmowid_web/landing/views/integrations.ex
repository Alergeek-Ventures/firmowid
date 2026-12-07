defmodule FirmowidWeb.Landing.Views.Integrations do
  @moduledoc """
  Public integrations page (`/integracje`): every external service Firmowid uses,
  what data reaches it and who enables it.

  The page is hidden until the new legal texts publish it (see
  `FirmowidWeb.Landing.Utilities.Integrations.published?/0`). While hidden, the
  address answers 404, the sitemap does not list it and the footer does not link
  it.
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Landing.Components.LegalPage, only: [legal_page: 1]

  alias FirmowidWeb.Landing.Utilities.Integrations

  @impl true
  def mount(_params, _session, socket) do
    if Integrations.published?() do
      {:ok,
       assign(socket,
         page_title: Integrations.title() <> " · Firmowid",
         meta_description: Integrations.description(),
         public_marketing?: true,
         groups: Integrations.groups(),
         privacy_note: Integrations.privacy_note()
       ), layout: false}
    else
      raise Ecto.NoResultsError, queryable: "integrations"
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.legal_page>
      <h1 class="text-4xl font-bold">{Integrations.title()}</h1>
      <p class="text-sm text-grey-600">
        {gettext("Last updated: December 7, 2026")}
      </p>
      <p>{Integrations.intro()}</p>

      <section :for={group <- @groups}>
        <h2>{group.title}</h2>
        <p>{group.intro}</p>
        <p :if={group.note}>{group.note}</p>

        <div :for={entry <- group.entries} class="wrap-break-word">
          <h3>{entry.name}</h3>
          <p>{entry.purpose}</p>
          <p><strong>{gettext("Data:")}</strong> {entry.data}</p>
          <p><strong>{gettext("When:")}</strong> {entry.activation}</p>
        </div>
      </section>

      <hr />
      <p>{@privacy_note}</p>
    </.legal_page>
    """
  end
end
