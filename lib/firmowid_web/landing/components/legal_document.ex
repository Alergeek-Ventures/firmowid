defmodule FirmowidWeb.Landing.Components.LegalDocument do
  @moduledoc """
  Renders a legal document kept as data: numbered sections, each a list of blocks.

  A document module (for example `FirmowidWeb.Landing.Utilities.DataProcessingTerms`)
  returns its sections already translated, so the page only lays them out inside
  `FirmowidWeb.Landing.Components.LegalPage.legal_page/1`.

  A section is `%{title: String.t(), blocks: [block]}`, where a block is one of:

    * `{:p, text}`: a paragraph,
    * `{:ol, [item]}`: the numbered paragraphs of a section,
    * `{:ul, [text]}`: a bulleted list,
    * `{:table, headers, rows}`: a table of plain-text cells.

  An item of a numbered list is `text`, `{:lead, lead, text}` (a bold label followed by the
  text), `{:list, intro, [text]}` (an intro, plain or `{:lead, lead}`, followed by a
  bulleted list) or `{:list, intro, [text], tail}` (the same, with a sentence after the list).
  """

  use FirmowidWeb, :html

  @type text :: String.t()
  @type item ::
          text()
          | {:lead, text(), text()}
          | {:list, text() | {:lead, text()}, [text()]}
          | {:list, text() | {:lead, text()}, [text()], text()}
  @type block :: {:p, text()} | {:ol, [item()]} | {:ul, [text()]} | {:table, [text()], [[text()]]}
  @type section :: %{title: text(), blocks: [block()]}

  @doc "Renders the sections of a legal document."
  @spec sections(map()) :: Phoenix.LiveView.Rendered.t()
  attr :sections, :list, required: true

  def sections(assigns) do
    ~H"""
    <section :for={section <- @sections}>
      <h2>{section.title}</h2>
      <.block :for={block <- section.blocks} block={block} />
    </section>
    """
  end

  attr :block, :any, required: true

  defp block(%{block: {:p, text}} = assigns) do
    assigns = assign(assigns, :text, text)

    ~H"""
    <p>{@text}</p>
    """
  end

  defp block(%{block: {:ol, items}} = assigns) do
    assigns = assign(assigns, :items, items)

    ~H"""
    <ol>
      <li :for={item <- @items}><.item item={item} /></li>
    </ol>
    """
  end

  defp block(%{block: {:ul, items}} = assigns) do
    assigns = assign(assigns, :items, items)

    ~H"""
    <ul>
      <li :for={item <- @items}>{item}</li>
    </ul>
    """
  end

  defp block(%{block: {:table, headers, rows}} = assigns) do
    assigns = assign(assigns, headers: headers, rows: rows)

    ~H"""
    <div class="overflow-x-auto">
      <table>
        <thead>
          <tr>
            <th :for={header <- @headers} scope="col">{header}</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows}>
            <td :for={cell <- row}>{cell}</td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  attr :item, :any, required: true

  defp item(%{item: {:lead, lead, text}} = assigns) do
    assigns = assign(assigns, lead: lead, text: text)

    ~H"""
    <strong>{@lead}</strong> {@text}
    """
  end

  defp item(%{item: {:list, intro, entries}} = assigns) do
    item(%{assigns | item: {:list, intro, entries, nil}})
  end

  defp item(%{item: {:list, intro, entries, tail}} = assigns) do
    assigns = assign(assigns, intro: intro, entries: entries, tail: tail)

    ~H"""
    <%= case @intro do %>
      <% {:lead, lead} -> %>
        <strong>{lead}</strong>
      <% text -> %>
        {text}
    <% end %>
    <ul>
      <li :for={entry <- @entries}>{entry}</li>
    </ul>
    <p :if={@tail}>{@tail}</p>
    """
  end

  defp item(assigns) do
    ~H"""
    {@item}
    """
  end
end
