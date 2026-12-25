defmodule Firmowid.Mailer.Components do
  @moduledoc """
  What every Firmowid email needs besides its layout (`Firmowid.Mailer.Letter`): the font
  stacks and their `@font-face` rules, absolute URLs of static files and the rendered string.
  """

  @font "Geist, Arial, Helvetica, sans-serif"
  @logo_font "Lexend, Arial, Helvetica, sans-serif"

  @doc "Converts a rendered email component into a string accepted by Swoosh."
  @spec to_html(Phoenix.LiveView.Rendered.t()) :: String.t()
  def to_html(rendered) do
    rendered
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_to_binary()
  end

  @doc "Font stack for inline styles in email templates."
  @spec font() :: String.t()
  def font, do: @font

  @doc "Font stack for the title in the header band; the rest of the email uses `font/0`."
  @spec logo_font() :: String.t()
  def logo_font, do: @logo_font

  @doc """
  `@font-face` rules for Geist and Lexend, served from the endpoint's static files.

  Without them every client falls back to Arial, since nobody has Geist or Lexend
  installed. Apple Mail, iOS Mail and Thunderbird load these files; Gmail strips the
  rules and keeps Arial. The `@media screen` wrapper hides them from desktop Outlook,
  which otherwise renders text in Times New Roman. The unicode ranges match
  assets/css/shared.css, so Polish letters come from the latin-ext files and Ukrainian
  ones from geist-cyrillic. Lexend has no Cyrillic.
  """
  @spec font_face_css() :: String.t()
  def font_face_css do
    """
    @media screen {
      @font-face {
        font-family: "Geist";
        font-style: normal;
        font-weight: 100 900;
        font-display: swap;
        src: url("#{static_url("fonts/geist-cyrillic.woff2")}") format("woff2");
        unicode-range: U+0301, U+0400-045F, U+0490-0491, U+04B0-04B1, U+2116;
      }
      @font-face {
        font-family: "Geist";
        font-style: normal;
        font-weight: 100 900;
        font-display: swap;
        src: url("#{static_url("fonts/geist-latin-ext.woff2")}") format("woff2");
        unicode-range: U+0100-02BA, U+02BD-02C5, U+02C7-02CC, U+02CE-02D7, U+02DD-02FF, U+0304, U+0308, U+0329, U+1D00-1DBF, U+1E00-1E9F, U+1EF2-1EFF, U+2020, U+20A0-20AB, U+20AD-20C0, U+2113, U+2C60-2C7F, U+A720-A7FF;
      }
      @font-face {
        font-family: "Lexend";
        font-style: normal;
        font-weight: 100 900;
        font-display: swap;
        src: url("#{static_url("fonts/lexend-latin-ext.woff2")}") format("woff2");
        unicode-range: U+0100-02BA, U+02BD-02C5, U+02C7-02CC, U+02CE-02D7, U+02DD-02FF, U+0304, U+0308, U+0329, U+1D00-1DBF, U+1E00-1E9F, U+1EF2-1EFF, U+2020, U+20A0-20AB, U+20AD-20C0, U+2113, U+2C60-2C7F, U+A720-A7FF;
      }
      @font-face {
        font-family: "Lexend";
        font-style: normal;
        font-weight: 100 900;
        font-display: swap;
        src: url("#{static_url("fonts/lexend-latin.woff2")}") format("woff2");
        unicode-range: U+0000-00FF, U+0131, U+0152-0153, U+02BB-02BC, U+02C6, U+02DA, U+02DC, U+0304, U+0308, U+0329, U+2000-206F, U+20AC, U+2122, U+2191, U+2193, U+2212, U+2215, U+FEFF, U+FFFD;
      }
      @font-face {
        font-family: "Geist";
        font-style: normal;
        font-weight: 100 900;
        font-display: swap;
        src: url("#{static_url("fonts/geist-latin.woff2")}") format("woff2");
        unicode-range: U+0000-00FF, U+0131, U+0152-0153, U+02BB-02BC, U+02C6, U+02DA, U+02DC, U+0304, U+0308, U+0329, U+2000-206F, U+20AC, U+2122, U+2191, U+2193, U+2212, U+2215, U+FEFF, U+FFFD;
      }
    }
    """
  end

  @doc "Absolute URL of a file in priv/static, so email clients can load it."
  @spec static_url(String.t()) :: String.t()
  def static_url(path) do
    Phoenix.VerifiedRoutes.static_url(FirmowidWeb.Core.Endpoint, "/#{path}")
  end
end
