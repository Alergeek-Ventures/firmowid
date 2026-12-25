defmodule Firmowid.Invoicing.LedgerSeal do
  @moduledoc """
  Proves that a document was in the books without showing the other documents.

  Each day's documents give one fingerprint, the day's root. A seal binds that root to the
  date and to the previous seal, so a seal stands for the whole history up to its day. An
  outsider who keeps a seal can later check that one document was in the books, and that no
  day sealed before it was rewritten since. For that they need the document's file, the
  entries of its day, the seal before that day, and the date and root of every later day up to
  the seal they keep.

  A proof of concept: nothing calls it, and it stores and publishes nothing.

  ## Example

  Three days in the books of a made-up foundation. A grant-maker receives Tuesday's seal on
  Tuesday evening and keeps it.

      iex> alias Firmowid.Invoicing.LedgerSeal
      iex> entries = fn documents ->
      ...>   checksums = Enum.map(documents, &Base.encode16(:crypto.hash(:sha256, &1)))
      ...>   {:ok, entries} = LedgerSeal.day_entries(checksums)
      ...>   entries
      ...> end
      iex> monday = entries.(["Invoice 1: chairs, 900 PLN", "Invoice 2: hall, 1500 PLN"])
      iex> tuesday = entries.(["Invoice 3: printing, 400 PLN", "Invoice 4: posters, 250 PLN"])
      iex> wednesday = entries.(["Invoice 5: catering, 2100 PLN"])
      iex> [monday_root, tuesday_root, wednesday_root] = Enum.map([monday, tuesday, wednesday], &LedgerSeal.day_root/1)
      iex> {:ok, monday_seal} = LedgerSeal.seal(nil, ~D[2026-03-02], monday_root)
      iex> {:ok, kept_seal} = LedgerSeal.seal(monday_seal, ~D[2026-03-03], tuesday_root)
      iex> {:ok, wednesday_seal} = LedgerSeal.seal(kept_seal, ~D[2026-03-04], wednesday_root)
      iex> # The foundation shows invoice 3, Tuesday's entries and Monday's seal.
      iex> LedgerSeal.includes?("Invoice 3: printing, 400 PLN", tuesday, tuesday_root)
      true
      iex> LedgerSeal.extends?(monday_seal, [{~D[2026-03-03], tuesday_root}], kept_seal)
      true
      iex> # Wednesday continues the history the grant-maker knows.
      iex> LedgerSeal.extends?(kept_seal, [{~D[2026-03-04], wednesday_root}], wednesday_seal)
      true
      iex> # Invoice 6 is made up later and slipped into Tuesday: the kept seal gives it away.
      iex> forged_root = LedgerSeal.day_root(entries.(["Invoice 3: printing, 400 PLN", "Invoice 4: posters, 250 PLN", "Invoice 6: consulting, 9000 PLN"]))
      iex> LedgerSeal.extends?(monday_seal, [{~D[2026-03-03], forged_root}], kept_seal)
      false

  ## Limits

    * A seal kept only in Firmowid proves nothing, because the whole chain can be calculated
      again. It starts to count when an outsider holds it, and only for the days up to it:
      later days stay open until they keep a newer seal.
    * The date in a seal is the company's claim. The outsider knows only that the document was
      in the books when they received the seal.
    * `includes?/3` alone says nothing about time: the same root must also be a link that
      `extends?/3` accepts up to the seal the outsider holds.
    * A document that was never entered is not detected. The seal covers the files of
      documents as Firmowid stores them, not the data entered next to them. An uploaded photo
      is shrunk first, so the original photo does not match.
    * The day's entries show how many documents that day had. An entry depends only on the
      file, so whoever holds or guesses a file can recognize it, and the same file has the
      same entry in the books of its seller and its buyer. Other days show a date and a root,
      which gives away a day without documents.
    * Never hand out the checksums themselves: together with a NIP and a date, an invoice's
      checksum makes its KSeF link.
  """

  @typedoc "A hashed checksum, safe to hand out where the checksum itself is not."
  @type entry :: binary()
  @type root :: binary()
  @type seal :: %{date: Date.t(), hash: binary()}

  # Different prefixes keep an entry, a root and a seal from ever standing for one another.
  @entry_prefix <<0>>
  @root_prefix <<1>>
  @seal_prefix <<2>>

  @no_previous_hash <<0::256>>

  @doc """
  Turns the SHA-256 checksums of one day's documents into its entries, in an order that does
  not depend on the order of the checksums.

  Takes the formats Firmowid stores: hex for files, Base64 or Base64URL for KSeF invoices.
  """
  @spec day_entries([String.t()]) :: {:ok, [entry()]} | {:error, {:invalid_checksum, String.t()}}
  def day_entries(checksums) do
    checksums
    |> Enum.reduce_while([], fn checksum, entries ->
      case decode(checksum) do
        {:ok, <<digest::binary-size(32)>>} -> {:cont, [entry(digest) | entries]}
        _ -> {:halt, {:error, {:invalid_checksum, checksum}}}
      end
    end)
    |> case do
      {:error, _reason} = error -> error
      entries -> {:ok, entries |> Enum.uniq() |> Enum.sort()}
    end
  end

  @doc "The fingerprint of a day with the given entries, as `day_entries/1` returns them."
  @spec day_root([entry()]) :: root()
  def day_root(entries), do: hash([@root_prefix | entries])

  @doc "Seals a day on top of the previous seal, or as the first day when there is none."
  @spec seal(seal() | nil, Date.t(), root()) :: {:ok, seal()} | {:error, :date_not_later}
  def seal(nil, date, root), do: {:ok, build_seal(@no_previous_hash, date, root)}

  def seal(%{date: previous_date, hash: previous_hash}, date, root) do
    if Date.after?(date, previous_date),
      do: {:ok, build_seal(previous_hash, date, root)},
      else: {:error, :date_not_later}
  end

  @doc "Whether the document, given as the bytes of its file, is among the entries behind the root."
  @spec includes?(binary(), [entry()], root()) :: boolean()
  def includes?(document, entries, root) do
    # Entries of another length would let one root stand for several lists.
    Enum.all?(entries, &match?(<<_::256>>, &1)) and entry(hash(document)) in entries and
      day_root(entries) == root
  end

  @doc """
  Whether the new seal continues the old one through the given days, each a date and its root.
  """
  @spec extends?(seal() | nil, [{Date.t(), root()}], seal()) :: boolean()
  def extends?(old_seal, links, new_seal) do
    links
    |> Enum.reduce_while({:ok, old_seal}, fn {date, root}, {:ok, previous} ->
      case seal(previous, date, root) do
        {:ok, seal} -> {:cont, {:ok, seal}}
        error -> {:halt, error}
      end
    end)
    |> Kernel.==({:ok, new_seal})
  end

  # The fixed lengths leave one way to read the hashed bytes, so one seal has one history.
  defp build_seal(<<_::256>> = previous_hash, date, <<_::256>> = root),
    do: %{date: date, hash: hash([@seal_prefix, previous_hash, Date.to_iso8601(date), root])}

  defp entry(digest), do: hash([@entry_prefix, digest])

  defp hash(data), do: :crypto.hash(:sha256, data)

  defp decode(checksum) when byte_size(checksum) == 64, do: Base.decode16(checksum, case: :mixed)

  defp decode(checksum) do
    checksum
    |> String.replace("+", "-")
    |> String.replace("/", "_")
    |> String.trim_trailing("=")
    |> Base.url_decode64(padding: false)
  end
end
