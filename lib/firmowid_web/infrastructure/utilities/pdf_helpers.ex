defmodule FirmowidWeb.Infrastructure.Utilities.PdfHelpers do
  @moduledoc """
  Helpers for PDF generation with Gotenberg.
  Handles asset embedding and HTML rendering.
  """

  import Phoenix.HTML, only: [html_escape: 1, safe_to_string: 1]

  alias Firmowid.Degradation
  alias Firmowid.ErrorKind

  require Logger

  @doc """
  Converts a remote image URL to a data URI.

  Fetches the image from the URL, detects MIME type, and returns
  a base64-encoded data URI suitable for embedding in HTML.

  Returns nil if the URL is nil or if fetching fails, which is reported (`Degradation`).

  ## Examples

      iex> url_to_data_uri("https://example.com/logo.png")
      "data:image/png;base64,iVBORw0KGgo..."

      iex> url_to_data_uri(nil)
      nil
  """
  def url_to_data_uri(nil), do: nil

  def url_to_data_uri(url) when is_binary(url) do
    case Req.get(url) do
      {:ok, %{status: 200, body: body, headers: headers}} ->
        mime_type = get_mime_type(headers, url)
        encoded = Base.encode64(body)
        "data:#{mime_type};base64,#{encoded}"

      {:ok, %{status: status}} ->
        Degradation.report({:http_status, status}, :pdf_image)
        nil

      {:error, reason} ->
        Degradation.report(reason, :pdf_image)
        nil
    end
  end

  @doc """
  Converts a local file to a data URI.

  Reads the file from the filesystem and returns a base64-encoded data URI.

  Returns nil if the path is nil or if reading fails.

  ## Examples

      iex> file_to_data_uri("priv/static/images/logo.png")
      "data:image/png;base64,iVBORw0KGgo..."

      iex> file_to_data_uri(nil)
      nil
  """
  def file_to_data_uri(nil), do: nil

  # sobelow_skip ["Traversal.FileModule"]
  # Callers pass hardcoded priv/static paths or nil, not user input.
  def file_to_data_uri(path) when is_binary(path) do
    case File.read(path) do
      {:ok, body} ->
        mime_type = guess_mime_type_from_url(path)
        encoded = Base.encode64(body)
        "data:#{mime_type};base64,#{encoded}"

      {:error, reason} ->
        Logger.error("Error reading file for PDF", error_kind: ErrorKind.classify(reason))
        nil
    end
  end

  defp get_mime_type(headers, url) do
    # Req returns headers as a map with list values
    # e.g., %{"content-type" => ["application/octet-stream"]}
    case Map.get(headers, "content-type") do
      [mime_type | _] ->
        mime_type |> String.split(";") |> List.first()

      nil ->
        # Fallback: guess from file extension
        guess_mime_type_from_url(url)
    end
  end

  defp guess_mime_type_from_url(url) do
    cond do
      String.ends_with?(url, ".png") -> "image/png"
      String.ends_with?(url, ".jpg") or String.ends_with?(url, ".jpeg") -> "image/jpeg"
      String.ends_with?(url, ".gif") -> "image/gif"
      String.ends_with?(url, ".svg") -> "image/svg+xml"
      String.ends_with?(url, ".webp") -> "image/webp"
      true -> "application/octet-stream"
    end
  end

  @doc """
  Renders a Phoenix template to an HTML string for PDF generation.

  Wraps the content in a complete HTML document with inlined CSS for Gotenberg.

  ## Options

    * `:page_margins` - page insets as a map of `:top`, `:right`, `:bottom` and
      `:left` pixel values. Defaults to zero insets, which suits a full-bleed
      single-page document whose container is sized to the full A4 sheet.
    * `:first_page_margin_top` - top inset in pixels for the first page only.
      Omitted by default, so the first page keeps the `:page_margins` top inset.
      Use it when repeating Gotenberg header/footer chrome needs more room on
      the first page than on continuation pages.
    * `:title` - title of the PDF, which viewers show instead of the file name.
      Without it Chromium takes the random name of the file it renders.

  Any document that overflows its page will spill the excess onto a further
  page, so single-page templates must size their container against
  `:page_margins` rather than assuming the full sheet.

  ## Examples

       iex> render_pdf_html(FirmowidUI.Invoicing.Components.SalesInvoice, :sales_invoice, assigns)
       "<!DOCTYPE html><html>...</html>"
  """
  def render_pdf_html(view_module, template, assigns, opts \\ []) do
    # Render template to string using Phoenix.Template
    # Template name needs to be a string with format
    template_name = to_string(template)

    content =
      Phoenix.Template.render_to_string(
        view_module,
        template_name,
        "html",
        assigns
      )

    # Inline CSS by reading the compiled app.css file
    # get_app_css/0 lets Geist and Lexend resolve to the fonts installed in the container
    css_content = get_app_css() <> pdf_pagination_css(opts)

    """
    <!DOCTYPE html>
    <html>
      <head>
        <meta charset="utf-8" />
        #{title_tag(opts[:title])}
        <style>
          #{css_content}
        </style>
      </head>
      <body class="document-lines">
        #{content}
      </body>
    </html>
    """
  end

  defp title_tag(nil), do: ""
  defp title_tag(title), do: "<title>#{title |> html_escape() |> safe_to_string()}</title>"

  # Paged-media rules so long documents flow across A4 pages instead of
  # clipping inside the single-page container. The `@page` margin is the single
  # source of truth for page insets: Chromium gives it precedence over the
  # `marginTop`/`marginBottom`/... Gotenberg request fields, which
  # `GotenbergClient` therefore does not send.
  #
  # Insets default to zero so a full-bleed single-page document keeps its whole
  # sheet. A document that repeats Gotenberg header/footer files passes
  # `:page_margins` to reserve room for them, plus `:first_page_margin_top` when
  # the first page needs a deeper top inset than continuation pages.
  defp pdf_pagination_css(opts) do
    """
    #{page_rule(page_margins(opts))}
    #{first_page_rule(Keyword.get(opts, :first_page_margin_top))}
    @media print {
      html { font-size: 16px; }
      html, body { height: auto; min-height: auto; }
      thead { display: table-header-group; break-inside: avoid; }
      tfoot { display: table-footer-group; break-inside: avoid; }
      tr { break-inside: avoid; page-break-inside: avoid; }
      h2, h3 { break-after: avoid; page-break-after: avoid; }
      .pdf-keep-together { break-inside: avoid; page-break-inside: avoid; }
    }
    """
  end

  defp page_rule(margins) do
    """
    @page {
      margin: #{margins.top}px #{margins.right}px #{margins.bottom}px #{margins.left}px;
    }
    """
  end

  defp first_page_rule(nil), do: ""

  defp first_page_rule(margin_top) do
    """
    @page :first {
      margin-top: #{margin_top}px;
    }
    """
  end

  defp page_margins(opts) do
    Map.merge(%{top: 0, bottom: 0, left: 0, right: 0}, Keyword.get(opts, :page_margins, %{}))
  end

  # sobelow_skip ["Traversal.FileModule"]
  # Reads a hardcoded path (priv/static/assets/app.css), not user input.
  defp get_app_css do
    css_path = Path.join(:code.priv_dir(:firmowid), "static/assets/app.css")

    case File.read(css_path) do
      {:ok, css} ->
        # The app.css faces load `/fonts/*.woff2`, which Chromium cannot fetch for the
        # inlined HTML, and a face that fails to load hides the installed font of the
        # same name. Dropping them lets Chromium use the Geist and Lexend fonts
        # installed in the Gotenberg image (deployment/Containerfile.gotenberg).
        String.replace(
          css,
          ~r/@font-face\s*\{[^}]*font-family:\s*["']?(?:Geist|Lexend)["']?\s*;[^}]*\}/,
          ""
        )

      {:error, reason} ->
        Logger.warning("Could not read app.css for PDF generation; PDF may lack styles",
          error_kind: ErrorKind.classify(reason)
        )

        ""
    end
  end
end
