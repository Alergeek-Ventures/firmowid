defmodule Firmowid.Invoicing.NeverInvoiced do
  @moduledoc """
  Transfers that have no invoice: taxes, payouts and moves between own accounts by nature, and those
  to payees people keep skipping, such as a parking meter, which Firmowid then skips on its own.

  A payee is known by its name. Firmowid learns it once people skipped several of its transfers,
  none was ever matched with anything and no document in Firmowid bears a similar name. Nothing is
  stored about the payee: a person who restores a transfer Firmowid skipped (`auto_skipped`) ends it,
  and so does the first match or document. A document also returns to pending what Firmowid had
  skipped.
  """

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Firmowid.Analysis
  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Core.Member
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  # How many transfers people skipped before Firmowid does it for them.
  @answers 3

  # An invoice from KSeF can come a few days after its payment.
  @invoice_wait_days 7

  # Older ones wait for a person, so that a wrong guess does not hide years of transfers when the
  # rule first runs or a bank is connected. A large number takes everything that waits.
  @days_back 60

  # A bank often names a payee otherwise than its invoice does: this many characters of the two names
  # in a row make them one.
  @shared_characters 10

  @doc """
  Skips the pending transfers to every payee Firmowid learned, booked in the last #{@days_back} days
  but not in the last #{@invoice_wait_days}. First returns to pending those it skipped earlier to a
  payee that has a document now, however old.
  """
  @spec skip(Scope.t()) :: :ok
  def skip(scope) do
    query = Ash.Query.filter(Transaction, not is_nil(creditor_name))
    payees = often_skipped(query, scope)
    skipped = auto_skipped(query, scope)

    # The documents are read only when a transfer may depend on them.
    if payees != [] or skipped != [] do
      documented = documented(scope)
      restore_documented(skipped, documented, scope)
      skip_learned(payees, documented, scope)
    end

    :ok
  end

  @doc """
  Called after a person skipped the transfer: does the same as `skip/1` for its payee when that was
  the answer Firmowid needed, and tells whether it learned the payee.
  """
  @spec answered?(Transaction.t(), Scope.t()) :: boolean()
  def answered?(%{creditor_name: nil}, _scope), do: false

  def answered?(transaction, scope) do
    payee = payee(transaction)

    payees =
      Transaction
      |> Ash.Query.filter(string_downcase(creditor_name) == ^payee)
      |> often_skipped(scope)

    payees != [] and Enum.any?(skip_learned(payees, documented(scope), scope))
  end

  @doc "Leaves out taxes, transfers between own accounts and payouts to the team."
  @spec reject_uninvoiced([Transaction.t()], Scope.t()) :: [Transaction.t()]
  def reject_uninvoiced([], _scope), do: []

  # The recipient and the bank's code tell them, so each is checked once: years of transfers go to
  # few of them.
  def reject_uninvoiced(transactions, scope) do
    own_accounts = OwnAccounts.load(scope)
    payout_accounts = payout_accounts(scope)

    uninvoiced =
      for transaction <- Enum.uniq_by(transactions, &recipient/1),
          Analysis.public_levy(transaction) != nil or
            OwnAccounts.transfer?(transaction, own_accounts) or
            MapSet.member?(payout_accounts, AccountNumber.key(transaction.creditor_account)),
          into: MapSet.new(),
          do: recipient(transaction)

    Enum.reject(transactions, &MapSet.member?(uninvoiced, recipient(&1)))
  end

  # The bank itself is the recipient of its fees and of currency exchanges.
  defp recipient(transaction),
    do: {transaction.creditor_name, transaction.creditor_account, transaction.revolut_transaction_code}

  # Transfers to the team are payouts, which have no invoices. An accountant does not see the
  # account numbers, so they are read apart and only the transfers they leave out tell of them.
  defp payout_accounts(%{tenant: organization_id}) do
    scope =
      Scope.new!(%SystemActor{org_id: organization_id, role: :payout_recognizer}, organization_id)

    [scope: scope, query: [select: [:bank_account_number]]]
    |> Member.list!()
    |> MapSet.new(&AccountNumber.key(&1.bank_account_number))
    |> MapSet.delete(nil)
  end

  defp often_skipped(query, scope) do
    query =
      query
      |> Ash.Query.filter(amount[:amount] < 0 and not auto_skipped)
      |> Ash.Query.select([:creditor_name])

    answers =
      %{reconciliation: :skipped}
      |> Finances.list_transactions!(scope: scope, query: query)
      |> Enum.frequencies_by(&payee/1)

    # Banks write these where they have no name.
    for {payee, count} <- answers,
        count >= @answers,
        String.trim(payee) not in ["", "n/a"],
        do: payee
  end

  # Those Firmowid skipped that still are.
  defp auto_skipped(query, scope) do
    Finances.list_transactions!(%{reconciliation: :skipped},
      scope: scope,
      query: Ash.Query.filter(query, auto_skipped)
    )
  end

  # A document that appeared after Firmowid skipped tells that it guessed wrong.
  defp restore_documented(skipped, documented, scope) do
    for {payee, transfers} <- Enum.group_by(skipped, &payee/1),
        documented?(payee, documented),
        transfer <- transfers do
      transfer |> Finances.auto_restore_transaction(scope: scope) |> allow_settled()
    end
  end

  # Somebody may have settled the transfer meanwhile.
  defp allow_settled({:ok, _transfer}), do: :ok
  defp allow_settled({:error, %Invalid{errors: [%StaleRecord{}]}}), do: :ok
  defp allow_settled({:error, error}), do: raise(error)

  defp skip_learned([], _documented, _scope), do: []

  defp skip_learned(payees, documented, scope) do
    transfers = transfers(payees, scope)
    invoiceable = transfers |> reject_uninvoiced(scope) |> Enum.group_by(&payee/1)

    kept =
      for transfer <- transfers,
          matched?(transfer) or restored?(transfer),
          into: MapSet.new(),
          do: payee(transfer)

    learned =
      Map.reject(invoiceable, fn {payee, transfers} ->
        # A tax or a payout skipped by hand is no answer about the payee.
        Enum.count(transfers, &answer?/1) < @answers or MapSet.member?(kept, payee) or
          documented?(payee, documented)
      end)

    learned |> Enum.flat_map(fn {_payee, transfers} -> transfers end) |> skip_pending(scope)
    Map.keys(learned)
  end

  defp transfers(payees, scope) do
    Finances.list_transactions!(%{},
      scope: scope,
      query:
        Ash.Query.filter(
          Transaction,
          amount[:amount] < 0 and string_downcase(creditor_name) in ^payees
        ),
      load: [:reconciliation_status]
    )
  end

  defp payee(%{creditor_name: name}), do: String.downcase(name)

  defp answer?(transfer), do: transfer.reconciliation_status == :skipped and not transfer.auto_skipped

  defp matched?(transfer), do: transfer.reconciliation_status == :matched

  defp restored?(transfer), do: transfer.auto_skipped and not transfer.skip_invoicing

  defp skip_pending(transfers, scope) do
    today = LocalDate.today()
    booked = Date.range(Date.add(today, -@days_back), Date.add(today, -@invoice_wait_days))

    pending =
      Enum.filter(
        transfers,
        &(&1.reconciliation_status == :pending and &1.booking_date in booked)
      )

    # One that seems to pay an invoice waits for a person to say so.
    offered =
      if pending == [],
        do: [],
        else:
          InvoiceMatching.recommendations(
            pending,
            scope,
            RecommendationThresholds.high_threshold()
          )

    offered_ids = MapSet.new(offered, fn {_invoice, transaction, _score} -> transaction.id end)

    for transfer <- pending, not MapSet.member?(offered_ids, transfer.id) do
      transfer |> Finances.auto_skip_transaction(scope: scope) |> allow_settled()
    end
  end

  # The names on cost invoices and on the payments a person expects to make.
  defp documented(scope) do
    cost_invoices =
      Invoicing.list_cost_invoices!(%{},
        scope: scope,
        query: Ash.Query.select(CostInvoice, [:seller, :seller_display_name])
      )

    expected =
      %{fulfilled: false, forecast: false}
      |> Finances.list_expected_transactions!(scope: scope)
      |> Enum.filter(&Money.negative?(&1.amount))

    names =
      Enum.flat_map(cost_invoices, &[&1.seller, &1.seller_display_name]) ++
        Enum.map(expected, & &1.counterparty_name)

    keys =
      for name <- names,
          key = key(name),
          key != "",
          uniq: true,
          do: key

    %{keys: keys, pieces: keys |> Enum.flat_map(&pieces/1) |> MapSet.new()}
  end

  # A bank writes "ACME SP Z O O WARSZAWA" for the seller "Acme". Taking two payees for one only
  # means that Firmowid keeps asking, or asks again about transfers it had skipped.
  defp documented?(payee, %{keys: keys, pieces: pieces}) do
    key = key(payee)

    Enum.any?(keys, &(String.contains?(key, &1) or String.contains?(&1, key))) or
      Enum.any?(pieces(key), &MapSet.member?(pieces, &1))
  end

  # Every run of @shared_characters characters of the name, spaces aside; a shorter name has none.
  defp pieces(key) do
    key
    |> String.replace(" ", "")
    |> String.graphemes()
    |> Enum.chunk_every(@shared_characters, 1, :discard)
    |> Enum.map(&Enum.join/1)
  end

  # Without legal forms, wherever they stand, and without Polish letters, which banks drop.
  defp key(name), do: CategoryReview.key(CounterpartyDetection.normalize_name(name) || "")
end
