defmodule Firmowid.Invoicing.TransferProposals do
  @moduledoc """
  Proposes answers for the transfers that wait for one (`Firmowid.Finances.TransactionProposal`), by
  rules and without a language model. The first that fits decides:

    1. an invoice, as the inbox recommends it,
    2. a tax or ZUS, by the recipient's account,
    3. a transfer between the company's own accounts,
    4. a payout, by the account of a team member,
    5. no invoice, when people skipped every earlier transfer to the payee they answered about, at least
       three of them, and no document in Firmowid bears a similar name.

  Nothing is answered for anybody: a person applies or rejects what this proposes.
  """

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Firmowid.Analysis
  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.OwnAccounts
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.TransactionProposal
  alias Firmowid.Finances.TransactionProposal.Changes.DescribeTransfer
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.NeverInvoiced
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Scope

  require Ash.Query

  # How many transfers to a payee people skipped before Firmowid proposes it for the next one.
  @skips 3

  # A bank often names a payee otherwise than its invoice does: this many characters of the two names
  # in a row make them one.
  @shared_characters 10

  @doc """
  Proposes what the rules tell about every pending transfer, and withdraws the proposals they no
  longer tell. Running it again changes nothing. `scope` is `InvoiceMatching.matcher_scope/1`.
  """
  @spec refresh(Scope.t()) :: :ok
  def refresh(scope) do
    stored = stored(scope)
    by_transfer = Map.new(stored, &{&1.transaction_id, &1})

    told =
      for {transfer, answer} <-
            scope |> InvoiceMatching.list_pending_transactions() |> answers(scope),
          into: %{},
          do: {transfer.id, {transfer, answer, DescribeTransfer.fingerprint(answer, transfer)}}

    for {id, {transfer, answer, fingerprint}} <- told,
        not known?(by_transfer[id], fingerprint),
        do: transfer |> Finances.propose_transaction_answer(answer, scope: scope) |> allow_changed()

    for %{state: :pending} = proposal <- stored,
        not match?(
          {_transfer, _answer, fingerprint} when fingerprint == proposal.fingerprint,
          told[proposal.transaction_id]
        ),
        do: proposal |> Finances.withdraw_transaction_proposal(scope: scope) |> allow_changed()

    :ok
  end

  # The pending ones also of the transfers settled meanwhile, which somebody may return to pending.
  defp stored(scope) do
    query =
      Ash.Query.filter(
        TransactionProposal,
        state == :pending or transaction.reconciliation_status == :pending
      )

    Finances.read_transaction_proposals!(query: query, scope: scope)
  end

  # Proposing it would change nothing, and this runs every hour.
  defp known?(nil, _fingerprint), do: false

  defp known?(proposal, fingerprint) do
    fingerprint in proposal.rejected_fingerprints or
      (proposal.fingerprint == fingerprint and proposal.state != :withdrawn)
  end

  # Another answer has just replaced the proposal, or somebody settled the transfer or answered meanwhile.
  defp allow_changed({:ok, _proposal}), do: :ok
  defp allow_changed({:error, %Invalid{errors: [%StaleRecord{}]}}), do: :ok
  defp allow_changed({:error, error}), do: raise(error)

  defp answers([], _scope), do: []

  defp answers(pending, scope) do
    invoices =
      for {invoice, transfer, _score} <-
            InvoiceMatching.recommendations(
              pending,
              scope,
              RecommendationThresholds.high_threshold()
            ),
          do: {transfer, invoice_answer(invoice)}

    matched = MapSet.new(invoices, fn {transfer, _answer} -> transfer.id end)
    own_accounts = OwnAccounts.load(scope)
    payout_accounts = NeverInvoiced.payout_accounts(scope)

    {told, left} =
      pending
      |> Enum.reject(&(&1.id in matched))
      |> Enum.map(&{&1, by_account(&1, own_accounts, payout_accounts)})
      |> Enum.split_with(fn {_transfer, answer} -> answer end)

    invoices ++ told ++ skipped_payees(for({transfer, nil} <- left, do: transfer), scope)
  end

  defp invoice_answer(%CostInvoice{id: id}), do: %{kind: :connect_invoice, reason: :invoice_match, cost_invoice_id: id}

  defp invoice_answer(%SalesInvoice{id: id}), do: %{kind: :connect_invoice, reason: :invoice_match, sales_invoice_id: id}

  defp by_account(transfer, own_accounts, payout_accounts) do
    outgoing? = Money.negative?(transfer.amount)

    cond do
      outgoing? and Analysis.public_levy(transfer) != nil ->
        %{kind: :tax, reason: :public_levy}

      OwnAccounts.transfer?(transfer, own_accounts) ->
        %{kind: :own_transfer, reason: :own_account}

      # Salaries are linked only to transfers in PLN.
      outgoing? and Money.to_currency_code(transfer.amount) == :PLN and
          MapSet.member?(payout_accounts, AccountNumber.key(transfer.creditor_account)) ->
        %{kind: :salary, reason: :payout_account}

      true ->
        nil
    end
  end

  defp skipped_payees(transfers, scope) do
    by_payee =
      transfers
      |> Enum.filter(&Money.negative?(&1.amount))
      |> Enum.group_by(&payee/1)
      |> Map.delete(nil)

    # What was linked and the documents are read only when a transfer depends on them.
    case Map.take(by_payee, often_skipped(by_payee, scope)) do
      none when none == %{} ->
        []

      candidates ->
        invoiced = linked_payees(scope)
        documented = documented(scope)

        for {payee, transfers} <- candidates,
            payee not in invoiced and not documented?(payee, documented),
            transfer <- transfers,
            do: {transfer, %{kind: :no_invoice, reason: :payee_history}}
    end
  end

  defp often_skipped(by_payee, _scope) when by_payee == %{}, do: []

  defp often_skipped(_by_payee, scope) do
    query =
      Transaction
      |> Ash.Query.filter(amount[:amount] < 0 and not is_nil(creditor_name))
      |> Ash.Query.select([:creditor_name])

    counts =
      %{reconciliation: :skipped}
      |> Finances.list_transactions!(query: query, scope: scope)
      |> Enum.frequencies_by(&payee/1)

    for {payee, count} <- counts, count >= @skips, do: payee
  end

  # Linked to an invoice, a salary or an expected payment: none of them is a payee without documents.
  defp linked_payees(scope) do
    query =
      Transaction
      |> Ash.Query.filter(amount[:amount] < 0 and not is_nil(creditor_name))
      |> Ash.Query.select([:creditor_name])
      |> Ash.Query.distinct([:creditor_name])

    %{reconciliation: :matched}
    |> Finances.list_transactions!(query: query, scope: scope)
    |> MapSet.new(&payee/1)
  end

  # The names on cost invoices and on the payments the company expects or expected to make.
  defp documented(scope) do
    sellers =
      %{}
      |> Invoicing.list_cost_invoices!(
        query: Ash.Query.select(CostInvoice, [:seller, :seller_display_name]),
        scope: scope
      )
      |> Enum.flat_map(&[&1.seller, &1.seller_display_name])

    expected =
      for %{amount: amount} = payment <-
            Finances.list_expected_transactions!(%{pending_at_bank: false}, scope: scope),
          Money.negative?(amount),
          do: payment.counterparty_name || payment.description

    keys = for name <- sellers ++ expected, key = key(name), uniq: true, do: joined(key)
    %{keys: keys, pieces: keys |> Enum.flat_map(&pieces/1) |> MapSet.new()}
  end

  # A bank writes "ACME SP Z O O WARSZAWA" for the seller "Acme". Taking two payees for one only
  # means that Firmowid does not propose.
  defp documented?(payee, %{keys: keys, pieces: pieces}) do
    payee = joined(payee)

    Enum.any?(keys, &(String.contains?(payee, &1) or String.contains?(&1, payee))) or
      Enum.any?(pieces(payee), &MapSet.member?(pieces, &1))
  end

  # "Foto Lux" is "Fotolux".
  defp joined(key), do: String.replace(key, " ", "")

  # Every run of @shared_characters characters of the name; a shorter name has none.
  defp pieces(key) do
    key
    |> String.graphemes()
    |> Enum.chunk_every(@shared_characters, 1, :discard)
    |> Enum.map(&Enum.join/1)
  end

  # Banks write "n/a" where they have no name.
  defp payee(%{creditor_name: name}) do
    key = key(name)
    if key != "n a", do: key
  end

  # Without legal forms, wherever they stand, and without Polish letters, which banks drop.
  defp key(name) do
    with normalized when is_binary(normalized) <- CounterpartyDetection.normalize_name(name),
         key when key != "" <- CategoryReview.key(normalized),
         do: key,
         else: (_no_name -> nil)
  end
end
