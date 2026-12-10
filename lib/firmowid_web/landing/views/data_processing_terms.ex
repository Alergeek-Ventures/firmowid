defmodule FirmowidWeb.Landing.Views.DataProcessingTerms do
  @moduledoc """
  Public Data Processing Terms page (`/zasady-powierzenia`), an annex to the Terms of
  Service; its text is `FirmowidWeb.Landing.Utilities.DataProcessingTerms`.

  The page is hidden until the new legal texts publish it, on the same switch as the
  integrations page (`FirmowidWeb.Landing.Utilities.Integrations.published?/0`). While
  hidden, the address answers 404, the sitemap does not list it and the footer does
  not link it.
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Landing.Components.LegalDocument, only: [sections: 1]
  import FirmowidWeb.Landing.Components.LegalPage, only: [legal_page: 1]

  alias Firmowid.Core.Terms
  alias FirmowidWeb.Landing.Utilities.DataProcessingTerms
  alias FirmowidWeb.Landing.Utilities.Integrations

  @impl true
  def mount(_params, _session, socket) do
    if Integrations.published?() do
      as_of = Terms.version() |> Date.from_iso8601!() |> format_date()

      {:ok,
       assign(socket,
         page_title: DataProcessingTerms.title() <> " · Firmowid",
         meta_description: DataProcessingTerms.description(),
         public_marketing?: true,
         as_of: as_of,
         sections: DataProcessingTerms.sections(as_of)
       ), layout: false}
    else
      raise Ecto.NoResultsError, queryable: "data_processing_terms"
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.legal_page>
      <h1 class="text-4xl font-bold">{DataProcessingTerms.title()}</h1>
      <p class="text-sm text-grey-600">
        {gettext("Last updated: %{date}", date: @as_of)}
      </p>
      <p>{DataProcessingTerms.intro()}</p>
      <.sections sections={@sections} />
    </.legal_page>
    """
  end

  defp format_date(date) do
    Firmowid.Cldr.Date.to_string!(date,
      format: :long,
      locale: Gettext.get_locale(Firmowid.Gettext)
    )
  end
end
