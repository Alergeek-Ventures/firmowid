defmodule FirmowidWeb.Terms.Utilities.Amendment do
  @moduledoc """
  What the versions of the legal texts (`Firmowid.Core.Terms`) change, told to the
  owner in a few sentences in the inbox and on the amendment's page. With each new
  version its changes replace `current/0`, and those of the version before move to
  `previous/0`, for an owner who has not accepted that one either.

  The sentence of the inbox item is written by hand apart from these, in `terms_context/1` of
  `FirmowidWeb.Inbox.Utilities.Queue.Settings`: change it with each version too.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Core.Terms
  alias Firmowid.TimeFormatter

  @type change :: %{title: String.t(), body: String.t()}

  @doc "What the organization's owner is asked to accept: the changes since the version they accepted."
  @spec changes(%{:previous_terms_accepted? => boolean(), optional(atom()) => any()}) :: [
          change()
        ]
  def changes(%{previous_terms_accepted?: true}), do: current()
  def changes(%{previous_terms_accepted?: false}), do: current() ++ previous()

  defp current do
    [
      %{
        title: gettext("Checking an account before you pay"),
        body:
          gettext(
            "When you check an account in Firmowid before paying, we will ask the VAT white list about it. The list will then also receive that account's number."
          )
      },
      %{
        title: gettext("AI tools without an account"),
        body:
          gettext(
            "Once they are available, anyone will be able to ask Firmowid through an AI app without signing up, and we will not store what they ask."
          )
      }
    ]
  end

  defp previous do
    [
      %{
        title: gettext("The assistant on Claude, with memory"),
        body:
          gettext(
            "Once you accept, the assistant moves to Claude models by Anthropic, through OpenRouter, and will remember your earlier conversations. Your data is not used to train models."
          )
      }
    ]
  end

  @doc "The day the current version takes effect, as the texts name it: \"14 stycznia 2027\"."
  @spec effective_date() :: String.t()
  def effective_date, do: format(Terms.effective_on())

  @doc "The day the version now in effect took effect, for an organization suspended for not accepting it."
  @spec binding_since() :: String.t()
  def binding_since, do: format(Terms.binding_since())

  defp format(date), do: TimeFormatter.format_date(date, "d MMMM y")
end
