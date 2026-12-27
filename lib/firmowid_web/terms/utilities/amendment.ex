defmodule FirmowidWeb.Terms.Utilities.Amendment do
  @moduledoc """
  What the versions of the legal texts (`Firmowid.Core.Terms`) change, told to the
  owner in a few sentences in the inbox and on the amendment's page. With each new
  version its changes replace `current/0`, and those of the version before move to
  `previous/0`, for an owner who has not accepted that one either.

  Three more texts are written by hand and name the change: the title and the sentence of the
  inbox item in `FirmowidWeb.Inbox.Utilities.Queue.Settings`, and the heading and tab title
  of the amendment's page. Change them with each version too. How to word an announcement is in
  the user-facing-text skill, "Announcing a change of the terms".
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
        title: gettext("You will be able to sign in with Facebook or Apple, without remembering a password"),
        body:
          gettext(
            "One password fewer to remember: once we turn it on, you will also be able to sign in with an account you already have. The provider you choose will pass us only your e-mail address and account identifier, and if you hide your address, Apple will forward our messages to you. If you do not sign in with Facebook or Apple, nothing changes for you."
          )
      }
    ]
  end

  defp previous do
    [
      %{
        title: gettext("Check a supplier's account before you pay"),
        body:
          gettext(
            "In transactions above PLN 15,000, a transfer to an account on the VAT white list lowers the risk that you answer for the supplier's unpaid VAT. To check it, we will pass that account's number to the register."
          )
      },
      %{
        title: gettext("Questions in an AI app without a Firmowid account"),
        body:
          gettext(
            "Once we turn it on, you will be able to check a company by its NIP this way, for example. We will not store the content of questions and answers."
          )
      },
      # From the version of 2026-12-29: an owner who has accepted neither agrees to it here too.
      %{
        title: gettext("The assistant on Claude, with memory"),
        body:
          gettext(
            "Once you accept, the assistant moves to Claude models by Anthropic, through OpenRouter, and will remember your earlier conversations. Your data is not used to train models."
          )
      }
    ]
  end

  @doc "What happens without an acceptance, told once beside the decision."
  @spec without_acceptance() :: String.t()
  def without_acceptance do
    gettext(
      "Without acceptance, the company's access will be paused from %{date} and will return as soon as you accept.",
      date: effective_date()
    )
  end

  @doc "The day the current version takes effect, as the texts name it: \"14 stycznia 2027\"."
  @spec effective_date() :: String.t()
  def effective_date, do: format(Terms.effective_on())

  @doc "The day the version now in effect took effect, for an organization suspended for not accepting it."
  @spec binding_since() :: String.t()
  def binding_since, do: format(Terms.binding_since())

  defp format(date), do: TimeFormatter.format_date(date, "d MMMM y")
end
