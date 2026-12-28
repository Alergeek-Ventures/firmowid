defmodule FirmowidWeb.BankSync.Utilities.ConnectionError do
  @moduledoc """
  What to tell a person whose bank connection could not be started.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances.RequisitionLimitReached

  @doc "Says that the month's connections are used up, when that is why; otherwise `message`."
  @spec text(term(), String.t()) :: String.t()
  def text(%Ash.Error.Invalid{errors: [%RequisitionLimitReached{}]}, _message) do
    gettext("This month's limit of new bank connections is used up. Try again at the start of next month.")
  end

  def text(_error, message), do: message
end
