defmodule Firmowid.SentryReports do
  @moduledoc """
  Lets a test receive the application's Sentry events as they would leave it, after the privacy
  filter, instead of sending them.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  # The helper configures the SDK itself.
  # credo:disable-for-next-line Checks.RejectDirectSentrySdk
  alias Elixir.Sentry, as: SentrySDK

  @doc """
  Sends `{:sentry_report, event}` to the calling test for each event, whichever process reports
  it. The SDK's configuration is global, so the test must not be async.
  """
  @spec receive_sentry_reports() :: :ok
  def receive_sentry_reports do
    test = self()

    SentrySDK.put_config(:before_send, fn event ->
      send(test, {:sentry_report, Firmowid.Sentry.before_send(event)})
      nil
    end)

    SentrySDK.put_config(:dsn, "http://public@localhost:1/1")

    on_exit(fn ->
      SentrySDK.put_config(:dsn, nil)
      SentrySDK.put_config(:before_send, {Firmowid.Sentry, :before_send})
    end)
  end
end
