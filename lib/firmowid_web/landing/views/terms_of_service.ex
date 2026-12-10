defmodule FirmowidWeb.Landing.Views.TermsOfService do
  @moduledoc """
  Public Terms of Service page (`/regulamin`); its text is
  `FirmowidWeb.Landing.Utilities.TermsOfService`. A new account accepts this version
  (`Firmowid.Core.Terms.version/0`) when it signs up.
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Landing.Components.LegalDocument, only: [sections: 1]
  import FirmowidWeb.Landing.Components.LegalPage, only: [legal_page: 1]

  alias Firmowid.Core.Terms
  alias FirmowidWeb.Landing.Utilities.TermsOfService

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: TermsOfService.title() <> " · Firmowid",
       meta_description: TermsOfService.description(),
       public_marketing?: true,
       intro: Terms.version() |> Date.from_iso8601!() |> format_date() |> TermsOfService.intro(),
       sections: TermsOfService.sections()
     ), layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.legal_page>
      <h1 class="text-4xl font-bold">{TermsOfService.title()}</h1>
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
