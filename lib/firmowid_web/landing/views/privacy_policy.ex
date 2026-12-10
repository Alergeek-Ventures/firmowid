defmodule FirmowidWeb.Landing.Views.PrivacyPolicy do
  @moduledoc """
  Public Privacy Policy page (`/polityka-prywatnosci`); its text is
  `FirmowidWeb.Landing.Utilities.PrivacyPolicy`, dated with the version of the legal
  texts (`Firmowid.Core.Terms.version/0`).
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Landing.Components.LegalDocument, only: [sections: 1]
  import FirmowidWeb.Landing.Components.LegalPage, only: [legal_page: 1]

  alias Firmowid.Core.Terms
  alias FirmowidWeb.Landing.Utilities.PrivacyPolicy

  @impl true
  def mount(_params, _session, socket) do
    date = Terms.version() |> Date.from_iso8601!() |> format_date()

    {:ok,
     assign(socket,
       page_title: PrivacyPolicy.title() <> " · Firmowid",
       meta_description: PrivacyPolicy.description(),
       public_marketing?: true,
       intro: PrivacyPolicy.intro(date),
       sections: PrivacyPolicy.sections()
     ), layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.legal_page>
      <h1 class="text-4xl font-bold">{PrivacyPolicy.title()}</h1>
      <p>{@intro}</p>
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
