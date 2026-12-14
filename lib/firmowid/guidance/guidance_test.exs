defmodule Firmowid.GuidanceTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Guidance
  alias Firmowid.Guidance.Delivery
  alias Firmowid.Guidance.Emails

  @today ~D[2027-01-14]

  # Noon in Poland, `days` before `today`.
  defp days_ago(days, today \\ @today), do: DateTime.new!(Date.add(today, -days), ~T[11:00:00], "Etc/UTC")

  # An organization on a paid plan, so the assistant email is not due unless asked for.
  defp organization(days, attributes \\ %{}) do
    Map.merge(
      %{
        id: "org",
        inserted_at: days_ago(days),
        billing_plan: :firma,
        plan_limit_decision_on: nil,
        welcome_period_ends_at: DateTime.shift(days_ago(days), day: 60)
      },
      attributes
    )
  end

  defp delivery(email, outcome, days),
    do: %Delivery{organization_id: "org", email: email, outcome: outcome, inserted_at: days_ago(days)}

  defp sent(emails), do: Enum.map(emails, &delivery(&1, :sent, 30))

  test "ChatGPT is due from the tenth day, the Analysis from the twentieth, in the catalog's order" do
    welcomed = sent([:welcome])

    assert Guidance.due([organization(9)], welcomed, @today) == []
    assert Guidance.due([organization(10)], welcomed, @today) == [{"org", [Emails.Chatgpt]}]

    assert Guidance.due([organization(20)], welcomed, @today) == [
             {"org", [Emails.Chatgpt, Emails.Analysis]}
           ]

    assert Guidance.due([organization(55, %{billing_plan: :free})], welcomed, @today) == [
             {"org", [Emails.Assistant, Emails.Chatgpt, Emails.Analysis]}
           ]

    assert Guidance.due([organization(200)], sent([:chatgpt]), @today) == [
             {"org", [Emails.Analysis]}
           ]
  end

  test "the ChatGPT email waits for the 7th of January 2027" do
    today = ~D[2027-01-05]
    organization = %{organization(200) | inserted_at: days_ago(200, today)}

    assert Guidance.due([organization], [], today) == [{"org", [Emails.Analysis]}]
  end

  test "the assistant email is due in the last ten days of a Free company's welcome period" do
    free = %{billing_plan: :free}

    assert Guidance.due([organization(49, free)], sent([:chatgpt, :analysis]), @today) == []

    assert Guidance.due([organization(50, free)], sent([:chatgpt, :analysis]), @today) == [
             {"org", [Emails.Assistant]}
           ]

    assert Guidance.due([organization(60, free)], sent([:chatgpt, :analysis]), @today) == []

    assert Guidance.due(
             [organization(50, %{billing_plan: :free, plan_limit_decision_on: @today})],
             sent([:chatgpt, :analysis]),
             @today
           ) == []
  end

  test "the welcome email is never dispatched; the organization's creation queues it" do
    assert Guidance.due([organization(0)], [], @today) == []
  end

  test "nothing is due on public holidays, nor on the 27th and 28th, the days of the email about closing the month" do
    for today <- [~D[2027-01-01], ~D[2027-01-06], ~D[2027-01-27], ~D[2027-01-28]] do
      assert Guidance.due([%{organization(200) | inserted_at: days_ago(200, today)}], [], today) ==
               []
    end
  end

  test "an organization rests three days after an email it got, and never gets one twice" do
    assert Guidance.due([organization(40)], [delivery(:welcome, :sent, 2)], @today) == []

    assert Guidance.due([organization(40)], [delivery(:welcome, :sent, 3)], @today) == [
             {"org", [Emails.Chatgpt, Emails.Analysis]}
           ]

    assert Guidance.due([organization(40)], [delivery(:chatgpt, :skipped, 1)], @today) == [
             {"org", [Emails.Analysis]}
           ]

    assert Guidance.due([organization(40)], sent([:chatgpt, :analysis]), @today) == []
  end

  test "links into Firmowid carry the email and its variant for PostHog; other links and images do not" do
    home = FirmowidWeb.Core.Endpoint.url()

    message =
      Swoosh.Email.new(
        html_body: ~s(<a href="#{home}/analiza">A</a><img src="#{home}/images/a.png"><a href="https://cal.com/x">B</a>),
        text_body: "Otwórz: #{home}/analiza\nTermin: https://cal.com/x"
      )

    tagged = Guidance.tag_links(message, :analysis, :first_month)

    utm =
      "utm_source=firmowid&utm_medium=email&utm_campaign=guidance_analysis&utm_content=first_month"

    assert tagged.html_body =~ ~s(href="#{home}/analiza?#{utm}")
    assert tagged.html_body =~ ~s(src="#{home}/images/a.png")
    assert tagged.html_body =~ ~s(href="https://cal.com/x")
    assert tagged.text_body =~ "#{home}/analiza?#{utm}\n"
    assert tagged.text_body =~ "https://cal.com/x"
  end
end
