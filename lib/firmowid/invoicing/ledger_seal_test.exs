defmodule Firmowid.Invoicing.LedgerSealTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.LedgerSeal
  alias Firmowid.Ksef

  doctest LedgerSeal

  @days [
    {~D[2026-03-02], ["chairs", "hall"]},
    {~D[2026-03-03], ["printing"]},
    {~D[2026-03-04], ["catering", "posters"]},
    {~D[2026-03-05], ["transport"]}
  ]

  test "a kept seal accepts honest later days and refuses a rewritten history" do
    kept = seal(Enum.take(@days, 3))
    assert LedgerSeal.extends?(kept, links(Enum.drop(@days, 3)), seal(@days))

    [monday, {tuesday, _}, {wednesday, documents}, thursday] = @days

    for {change, days} <- [
          replaced: [
            monday,
            {tuesday, ["printing, new amount"]},
            {wednesday, documents},
            thursday
          ],
          removed: [monday, {tuesday, ["printing"]}, {wednesday, ["catering"]}, thursday],
          backdated: [
            monday,
            {tuesday, ["printing", "added later"]},
            {wednesday, documents},
            thursday
          ],
          swapped: [monday, {tuesday, documents}, {wednesday, ["printing"]}, thursday]
        ] do
      rewritten = seal(days)

      # Recalculated from the first day, the rewritten chain is consistent in itself...
      assert LedgerSeal.extends?(nil, links(days), rewritten), "#{change}"
      # ...but it neither contains the kept seal nor continues it.
      refute LedgerSeal.extends?(nil, links(Enum.take(days, 3)), kept), "#{change}"
      refute LedgerSeal.extends?(kept, links(Enum.drop(days, 3)), rewritten), "#{change}"
    end
  end

  test "hashes entries, roots and seals the documented way" do
    sha256 = &:crypto.hash(:sha256, &1)
    entry = sha256.(<<0>> <> sha256.("chairs"))
    root = sha256.(<<1>> <> entry)
    first = %{date: ~D[2026-03-02], hash: sha256.(<<2, 0::256>> <> "2026-03-02" <> root)}
    second = %{date: ~D[2026-03-03], hash: sha256.(<<2>> <> first.hash <> "2026-03-03" <> root)}

    assert entries(["chairs"]) == [entry]
    assert LedgerSeal.day_root([entry]) == root
    assert LedgerSeal.seal(nil, first.date, root) == {:ok, first}
    assert LedgerSeal.seal(first, second.date, root) == {:ok, second}
  end

  test "a day must be later than the one sealed before it" do
    [first, second | _] = @days
    root = LedgerSeal.day_root(entries(["hall"]))

    for date <- [~D[2026-03-03], ~D[2026-03-02]] do
      assert LedgerSeal.seal(seal([first, second]), date, root) == {:error, :date_not_later}
    end

    refute LedgerSeal.extends?(nil, links([second, first]), seal([first, second]))
  end

  test "the root does not depend on the order or the format of checksums" do
    url_safe = Enum.map(["chairs", "hall", "posters"], &Ksef.compute_fa3_checksum/1)
    digests = Enum.map(url_safe, &Base.url_decode64!(&1, padding: false))

    assert {:ok, entries} = LedgerSeal.day_entries(url_safe)
    assert LedgerSeal.day_entries(Enum.reverse(url_safe, url_safe)) == {:ok, entries}
    assert LedgerSeal.day_entries(Enum.map(digests, &Base.encode64/1)) == {:ok, entries}

    assert LedgerSeal.day_entries(Enum.map(digests, &Base.encode16(&1, case: :lower))) ==
             {:ok, entries}

    for invalid <- ["pending_ref:X", "seed-" <> String.duplicate("a", 32), ""] do
      assert LedgerSeal.day_entries([hd(url_safe), invalid]) ==
               {:error, {:invalid_checksum, invalid}}
    end
  end

  test "a receipt refuses an altered file and altered entries" do
    entries = entries(["chairs", "hall"])
    root = LedgerSeal.day_root(entries)

    assert LedgerSeal.includes?("chairs", entries, root)
    refute LedgerSeal.includes?("chairs, new amount", entries, root)

    refute LedgerSeal.includes?(
             "added later",
             Enum.sort(entries(["added later"]) ++ entries),
             root
           )
  end

  test "one root cannot be read as two lists of entries" do
    [entry] = entries(["chairs"])
    <<head::binary-size(16), tail::binary-size(16)>> = entry
    # Shown as two entries of 32 bytes, the document is not among them.
    root = LedgerSeal.day_root([<<0::128>> <> head, tail <> <<0::128>>])

    refute LedgerSeal.includes?("chairs", [<<0::128>>, entry, <<0::128>>], root)
  end

  defp entries(documents) do
    {:ok, entries} =
      documents |> Enum.map(&Ksef.compute_fa3_checksum/1) |> LedgerSeal.day_entries()

    entries
  end

  defp links(days), do: Enum.map(days, fn {date, documents} -> {date, LedgerSeal.day_root(entries(documents))} end)

  defp seal(days) do
    Enum.reduce(links(days), nil, fn {date, root}, previous ->
      {:ok, seal} = LedgerSeal.seal(previous, date, root)
      seal
    end)
  end
end
