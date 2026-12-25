defmodule FirmowidWeb.Search.Components.SearchButton do
  @moduledoc """
  What opens the shared search (`FirmowidWeb.Search.Views.Palette`) from a page: the button in the
  toolbar of a list, and the command and the shortcut's label for other places.
  """

  use FirmowidWeb, :html

  alias FirmowidWeb.Search.Utilities.SearchIndex
  alias Phoenix.LiveView.Rendered

  @dialog_id "app-search"

  @doc "The DOM id of the search window."
  @spec dialog_id() :: String.t()
  def dialog_id, do: @dialog_id

  @doc "Opens the search with only the given kinds chosen; with none it searches everything."
  @spec open_search([SearchIndex.kind()]) :: JS.t()
  def open_search(kinds \\ []), do: JS.dispatch("search:open", to: "##{@dialog_id}", detail: %{kinds: kinds})

  @doc """
  Opens the search to choose the cost invoice that the transaction paid. The chosen one goes as
  `connect_invoice` to the page of the transaction.
  """
  @spec open_invoice_choice(String.t()) :: JS.t()
  def open_invoice_choice(transaction_id),
    do: JS.dispatch("search:open", to: "##{@dialog_id}", detail: %{kinds: [], transaction_id: transaction_id})

  @doc "Renders the square button of a list's toolbar, which opens the search on the list's kinds."
  @spec search_button(map()) :: Rendered.t()
  attr :kinds, :list, required: true, doc: "the kinds of records the list holds"
  attr :label, :string, required: true
  attr :class, :any, default: nil

  def search_button(assigns) do
    ~H"""
    <.icon_button
      size="big"
      variant="bare"
      label={@label}
      phx-click={open_search(@kinds)}
      aria-haspopup="dialog"
      class={["bg-grey-200 text-grey-900 hover:bg-grey-300 active:bg-grey-400", @class]}
    >
      <.search_icon class="size-5! stroke-[2.4]" />
    </.icon_button>
    """
  end

  @doc "Renders the shortcut that opens the search, as the person's keyboard writes it."
  @spec shortcut(map()) :: Rendered.t()
  attr :class, :any, default: nil

  def shortcut(assigns) do
    ~H"""
    <kbd class={["font-sans text-xs", @class]}>
      <span class="hidden in-data-mac:inline">⌘K</span><span class="in-data-mac:hidden">Ctrl K</span>
    </kbd>
    """
  end
end
