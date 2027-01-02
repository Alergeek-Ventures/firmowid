defmodule Firmowid.Guidance.News.Issue do
  @moduledoc """
  One monthly issue of the news email (`Firmowid.Guidance.News`): the post it leads to, the day
  it goes out and what it says. To prepare an issue, add a module with this behaviour to
  `Firmowid.Guidance.News.issues/0`; nothing goes out before a person approves it in the admin
  panel.

  The email only informs about changes in the service. It has no prices, offers, encouragement to
  take a higher plan or requests for a recommendation; a feature of a paid plan gets at most a
  neutral "from the Mini plan".
  """

  @typedoc "One of the main changes: what the reader can do now and where to find it."
  @type item :: %{title: String.t(), text: String.t()}

  @type content :: %{
          subject: String.t(),
          intro: String.t(),
          items: [item()],
          more: [String.t()]
        }

  @doc "The issue's key, such as \"2027-01\", recorded on its deliveries; never change it."
  @callback key() :: String.t()

  @doc "The day the issue starts to go out: the 14th, or the first working day after it."
  @callback send_on() :: Date.t()

  @doc "The full address of the post about the issue, where the email's button leads."
  @callback post_url() :: String.t()

  @doc """
  What the email says, with Gettext in the current locale: the subject, one sentence of
  introduction, the three to five biggest changes and, in `more`, the smaller ones in a few
  words each.
  """
  @callback content() :: content()
end
