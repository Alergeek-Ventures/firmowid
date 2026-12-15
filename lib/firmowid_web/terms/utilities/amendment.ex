defmodule FirmowidWeb.Terms.Utilities.Amendment do
  @moduledoc """
  What the current version of the legal texts (`Firmowid.Core.Terms`) changes,
  told to the owner in a few sentences in the inbox and on the amendment's page.
  Each new version replaces `summary/0`.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Terms
  alias Firmowid.TimeFormatter

  @doc "The title and body of the current version's summary."
  @spec summary() :: %{title: String.t(), body: String.t()}
  def summary do
    %{
      title: gettext("The assistant on Claude, with memory"),
      body:
        gettext(
          "Once you accept, the assistant moves to Claude models by Anthropic, through OpenRouter, and will remember your earlier conversations. Your data is not used to train models."
        )
    }
  end

  @doc "The day the current version takes effect, as the texts name it: \"29 grudnia 2026\"."
  @spec effective_date() :: String.t()
  def effective_date, do: TimeFormatter.format_date(Terms.effective_on(), "d MMMM y")
end
