defmodule Firmowid.NewsFixtures do
  @moduledoc """
  An issue of the news email (`Firmowid.Guidance.News`) for tests. Set it with
  `Application.put_env(:firmowid, :news_issues, [Firmowid.NewsFixtures.Issue])`.
  """

  defmodule Issue do
    @moduledoc false
    @behaviour Firmowid.Guidance.News.Issue

    @impl true
    def key, do: "2027-01"

    @impl true
    def send_on, do: ~D[2027-01-18]

    @impl true
    def post_url, do: "https://firmowid.pl/blog/styczen-2027"

    @impl true
    def content do
      %{
        subject: "What is new in January",
        intro: "Invoices take fewer clicks now.",
        items: [%{title: "Recurring invoices", text: "Firmowid issues them for you every month."}],
        more: ["Faster search"]
      }
    end
  end
end
