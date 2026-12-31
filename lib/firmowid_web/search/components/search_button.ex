defmodule FirmowidWeb.Search.Components.SearchButton do
  @moduledoc """
  What opens the shared search (`FirmowidWeb.Search.Views.Palette`): the command and the
  shortcut's label.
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
  Opens the search to choose the invoice that the transaction paid: a cost invoice for an expense, a
  sales invoice for an income. The chosen one goes as `connect_invoice` to the page of the transaction.
  """
  @spec open_invoice_choice(String.t()) :: JS.t()
  def open_invoice_choice(transaction_id),
    do: JS.dispatch("search:open", to: "##{@dialog_id}", detail: %{kinds: [], transaction_id: transaction_id})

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
