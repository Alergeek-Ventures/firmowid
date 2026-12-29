defmodule Firmowid.Oban.HealthTest do
  use ExUnit.Case, async: true

  alias Firmowid.Oban.Health

  test "a queue that does not run fails the check and is named" do
    name = start_oban(queues: [invoices: 1, emails: 1])
    assert Health.check(name) == %{status: "ok", message: "Oban is running"}

    # Unlike Oban.stop_queue/2, which sends a message, this returns when the queue has stopped.
    :ok = Oban.Queues.stop_queue(Oban.config(name), "emails")

    assert Health.check(name) == %{status: "error", message: "Queues not running: emails"}
  end

  test "a paused queue is named and does not fail the check" do
    name = start_oban(queues: [invoices: 1, emails: [limit: 1, paused: true]])

    assert Health.check(name) == %{
             status: "ok",
             message: "Oban is running, paused queues: emails"
           }
  end

  test "an instance that is not running fails the check" do
    assert Health.check(make_ref()) == %{status: "error", message: "Oban is not running"}
  end

  # The application's own instance has no queues in tests, so the check gets one that has.
  defp start_oban(opts) do
    name = make_ref()

    start_supervised!(
      {Oban,
       [
         name: name,
         repo: Firmowid.Repo,
         notifier: Oban.Notifiers.Isolated,
         peer: Oban.Peers.Isolated,
         stager: false,
         plugins: false
       ] ++ opts}
    )

    name
  end
end
