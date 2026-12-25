defmodule Firmowid.Invoicing.Matching.LicenceTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.Matching.Licence

  test "links nobody undid raise the level" do
    assert %{level: :asks, streak: 12, undone: 0, to_next: 18} = Licence.assess(auto_links(12))
    assert %{level: :acts, streak: 30, undone: 0, to_next: nil} = Licence.assess(auto_links(30))
  end

  test "an undone link takes the level away until a person links the pair again" do
    undone = [event(1, 40, :disconnect_transactions) | auto_links(31)]
    assert %{level: :suggests, streak: 0, undone: 1, to_next: 10} = Licence.assess(undone)

    # The automation linking the pair again does not take the undo back.
    assert %{level: :suggests, streak: 0, undone: 1} = Licence.assess([auto_link(1, 41) | undone])

    relinked = [event(1, 42, :connect_transactions, %{"source" => "manual"}) | undone]
    assert %{level: :acts, streak: 31, undone: 0} = Licence.assess(relinked)
  end

  test "disconnecting everything undoes each of its links" do
    disconnect_all = %{
      event(1, 40, :disconnect_all_transactions, %{"transaction_ids" => ["transaction-1"]})
      | data: %{}
    }

    assert %{level: :suggests, undone: 1} = Licence.assess([disconnect_all | auto_links(31)])
  end

  test "a link below the matching threshold does not count" do
    unsure =
      event(13, 13, :connect_transactions, %{"source" => "auto_match", "confidence_score" => 0.95})

    assert %{streak: 12} = Licence.assess([unsure | auto_links(12)])
  end

  defp auto_links(count), do: for(n <- 1..count, do: auto_link(n, n))

  defp auto_link(n, day),
    do: event(n, day, :connect_transactions, %{"source" => "auto_match", "confidence_score" => 0.9995})

  defp event(n, day, action, metadata \\ %{}) do
    %{
      record_id: "invoice-#{n}",
      action: action,
      occurred_at: DateTime.shift(~U[2026-01-01 08:00:00Z], day: day),
      data: %{"transaction_ids" => ["transaction-#{n}"]},
      metadata: metadata
    }
  end
end
