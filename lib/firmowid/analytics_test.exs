defmodule Firmowid.AnalyticsTest do
  @moduledoc "Regression coverage for the PostHog geolocation switch."
  use ExUnit.Case, async: false

  alias Firmowid.Analytics

  setup_all do
    config =
      PostHog.Config.validate!(
        supervisor_name: PostHog,
        api_key: "phc_test",
        test_mode: true,
        before_send: &Analytics.geoip/1
      )

    start_supervised!(PostHog.Supervisor.child_spec(config))
    :ok
  end

  setup do
    switch = Application.fetch_env!(:firmowid, :analytics_location_and_recordings)
    on_exit(fn -> Application.put_env(:firmowid, :analytics_location_and_recordings, switch) end)
    :ok
  end

  test "an account event carries the address only with geolocation on" do
    visitor = %{consent: :accepted, internal?: false, ip: "203.0.113.7"}

    set_switch(false)
    Analytics.capture_account_created(%{id: Ash.UUID.generate()}, :password, visitor)

    assert [off] = PostHog.Test.all_captured()
    assert off.properties["consent"] == "accepted"
    refute Map.has_key?(off.properties, "$ip")
    assert off.properties["$geoip_disable"] == true

    set_switch(true)
    Analytics.capture_account_created(%{id: Ash.UUID.generate()}, :password, visitor)

    assert [on, ^off] = PostHog.Test.all_captured()
    assert on.properties["$ip"] == "203.0.113.7"
    refute Map.has_key?(on.properties, "$geoip_disable")

    rejected = %{visitor | consent: :rejected}
    Analytics.capture_account_created(%{id: Ash.UUID.generate()}, :google, rejected)

    assert [rejected_event, ^on, ^off] = PostHog.Test.all_captured()
    assert rejected_event.properties["consent"] == "rejected"
    assert rejected_event.properties["$ip"] == "203.0.113.7"
  end

  defp set_switch(value), do: Application.put_env(:firmowid, :analytics_location_and_recordings, value)
end
