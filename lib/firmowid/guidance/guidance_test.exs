defmodule Firmowid.GuidanceTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Guidance
  alias Firmowid.Guidance.Delivery
  alias Firmowid.Guidance.Emails

  @today ~D[2027-01-14]

  # Noon in Poland, `days` before `today`.
  defp days_ago(days, today \\ @today), do: DateTime.new!(Date.add(today, -days), ~T[11:00:00], "Etc/UTC")

  # An organization without a plan that has the assistant, so the assistant emails are not due
  # unless asked for. Its welcome period started when it was created.
  defp organization(days, attributes \\ %{}) do
    Map.merge(
      %{
        id: "org",
        inserted_at: days_ago(days),
        welcome_period_ends_at: DateTime.shift(days_ago(days), day: 60),
        billing_plan: :no_plan
      },
      attributes
    )
  end

  defp delivery(email, outcome, days),
    do: %Delivery{organization_id: "org", email: email, outcome: outcome, inserted_at: days_ago(days)}

  defp sent(emails), do: Enum.map(emails, &delivery(&1, :sent, 30))

  test "ChatGPT is due from the seventh day, the Analysis from the twenty-first, in the catalog's order" do
    welcomed = sent([:welcome])

    assert Guidance.due([organization(6)], welcomed, @today) == []
    assert Guidance.due([organization(7)], welcomed, @today) == [{"org", [Emails.Chatgpt]}]
    assert Guidance.due([organization(20)], welcomed, @today) == [{"org", [Emails.Chatgpt]}]

    assert Guidance.due([organization(21)], welcomed, @today) == [
             {"org", [Emails.Chatgpt, Emails.Analysis]}
           ]

    assert Guidance.due([organization(55, %{billing_plan: :firma})], welcomed, @today) == [
             {"org", [Emails.Chatgpt, Emails.Analysis, Emails.Assistant]}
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

  test "the assistant email is due from the fourteenth day on every plan with the assistant" do
    others = sent([:chatgpt, :analysis])

    assert Guidance.due([organization(13, %{billing_plan: :free})], others, @today) == []

    for plan <- [:free, :mini, :przedsiebiorca, :firma] do
      assert Guidance.due([organization(14, %{billing_plan: plan})], others, @today) == [
               {"org", [Emails.Assistant]}
             ]
    end

    assert Guidance.due([organization(100)], others, @today) == []
  end

  test "the goodbye to the stronger assistant is due in the two weeks after the welcome period, below Przedsiębiorca" do
    others = sent([:chatgpt, :analysis, :assistant])

    for days <- [61, 74], plan <- [:free, :mini] do
      assert Guidance.due([organization(days, %{billing_plan: plan})], others, @today) == [
               {"org", [Emails.AssistantWelcomeEnd]}
             ]
    end

    assert Guidance.due([organization(60, %{billing_plan: :free})], others, @today) == []
    assert Guidance.due([organization(75, %{billing_plan: :free})], others, @today) == []

    assert Guidance.due([organization(61, %{billing_plan: :przedsiebiorca})], others, @today) ==
             []
  end

  test "the welcome email is never dispatched; the organization's creation queues it" do
    assert Guidance.due([organization(0)], [], @today) == []
  end

  test "nothing is due on public holidays, nor in the two days before the emails about closing the month" do
    for today <- [~D[2027-01-01], ~D[2027-01-06], ~D[2027-06-29], ~D[2027-06-30]] do
      assert Guidance.due([%{organization(200) | inserted_at: days_ago(200, today)}], [], today) ==
               []
    end
  end

  test "the emails about closing the month are due on its first working day, ahead of the others, from the seventh day" do
    # The 1st of January is a holiday, and the 2nd and 3rd a weekend.
    first_working_day = ~D[2027-01-04]

    due = fn days, delivered, today ->
      organization = %{organization(200) | inserted_at: days_ago(days, today)}

      case Guidance.due([organization], delivered, today) do
        [{"org", emails}] -> emails
        [] -> []
      end
    end

    assert [
             Emails.MonthCloseIntroduction,
             Emails.MonthCloseReminder,
             Emails.MonthCloseLastReminder | _others
           ] = due.(200, [], first_working_day)

    assert [Emails.MonthCloseReminder, Emails.MonthCloseLastReminder | _others] =
             due.(200, sent([:month_close_introduction]), first_working_day)

    assert Emails.MonthCloseIntroduction in due.(7, [], first_working_day)
    refute Emails.MonthCloseIntroduction in due.(6, [], first_working_day)
    refute Emails.MonthCloseIntroduction in due.(200, [], ~D[2027-01-05])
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
