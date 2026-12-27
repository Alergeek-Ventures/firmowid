defmodule Firmowid.SentryTest do
  @moduledoc "Checks what an error report may tell about the person whose request failed."
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  # The test builds the event the way the SDK does.
  # credo:disable-for-next-line Checks.RejectDirectSentrySdk
  alias Elixir.Sentry, as: SentrySDK
  alias Firmowid.Sentry

  @address "203.0.113.7"

  test "an error report carries neither the visitor's address nor what they sent" do
    conn =
      :post
      |> conn("/mcp-bez-konta?nip=secret", ~s({"nip": "secret"}))
      |> put_req_header("x-forwarded-for", @address)
      |> put_req_header("cf-connecting-ip", @address)
      |> Map.put(:remote_ip, {203, 0, 113, 7})

    SentrySDK.PlugContext.call(
      conn,
      SentrySDK.PlugContext.init(
        body_scrubber: {Sentry, :scrub_body},
        header_scrubber: {Sentry, :scrub_headers},
        cookie_scrubber: {Sentry, :scrub_cookies},
        url_scrubber: {Sentry, :scrub_url}
      )
    )

    event =
      SentrySDK.Event.create_event(
        exception: RuntimeError.exception("secret"),
        event_source: :plug,
        user: %{id: "1", ip_address: @address},
        tags: %{address: @address},
        extra: %{address: @address}
      )

    # Without this the test would pass on an event that never had the address.
    assert event.request.env["REMOTE_ADDR"] == @address

    sent = Sentry.before_send(event)

    assert %{url: "http://www.example.com/mcp-bez-konta", env: %{"SERVER_NAME" => _name}} =
             sent.request

    # The original exception stays in the application; the SDK does not send it.
    report =
      inspect(%{sent | original_exception: nil}, limit: :infinity, printable_limit: :infinity)

    refute report =~ @address
    refute report =~ "secret"
  end

  # Sentry discards a longer tag, and with it the reason.
  test "an error kind given by the caller is cut to the length Sentry keeps" do
    event =
      SentrySDK.Event.create_event(
        exception: RuntimeError.exception("secret"),
        tags: %{error_kind: String.duplicate("k", 300)}
      )

    assert Sentry.before_send(event).tags.error_kind == String.duplicate("k", 200)
  end
end
