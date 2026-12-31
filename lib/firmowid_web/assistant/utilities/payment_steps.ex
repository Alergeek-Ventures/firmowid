defmodule FirmowidWeb.Assistant.Utilities.PaymentSteps do
  @moduledoc """
  Foretells what each call of an approval card that links transfers, or takes them off, meets once the
  calls before it ran.

  Approved calls run one by one and each is saved on its own, so a plan whose later step is refused stays
  done in half. The card therefore offers a plan only when every step goes through. This reads the records
  once and replays the calls on them in order, by the rules of the write, without saving anything. What it
  cannot foretell it refuses.

  `@followed` lists the tools it can foretell. A step of any other tool, also of one added later, may share
  no transfer, invoice, expected payment, salary or part of a business trip with another step: on records of
  its own the card's preview of the call tells enough.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Forbidden
  alias Firmowid.Core.Member
  alias Firmowid.Delegations
  alias Firmowid.ErrorKind
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Actions.PaymentMatchRefusal
  alias Firmowid.Invoicing.Changes.AssignTransferAmounts
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Scope

  require Logger

  @invoice_links %{
    "connect_sales_invoice_transactions" => :sales,
    "connect_cost_invoice_transactions" => :cost
  }
  @links Map.put(@invoice_links, "connect_expected_transaction_transactions", :expected)
  @unlinks %{
    "disconnect_sales_invoice_transactions" => :sales,
    "disconnect_cost_invoice_transactions" => :cost,
    "disconnect_expected_transaction_transactions" => :expected
  }
  # The tools that take a transfer off a salary or a business trip, whatever it is matched with, and the
  # ones that assign it to one, with what tells it.
  @releases %{
    "disconnect_transaction_salary" => :has_salary?,
    "disconnect_transaction_delegation" => :has_delegation?
  }
  @assignments %{
    "connect_transaction_salary" => :has_salary?,
    "connect_transaction_delegation" => :has_delegation?
  }
  @transfer_skips ~w(skip_transaction_for_matching restore_transaction_for_matching)
  @invoice_skips %{"skip_sales_invoice" => :sales, "skip_cost_invoice" => :cost}

  # The tools whose steps are replayed in full, and at the end the ones that neither read nor change how
  # anything is settled. `Changes.with_earlier_emails/1` counts the e-mails of a card.
  @followed Map.keys(@links) ++
              Map.keys(@unlinks) ++
              Map.keys(@releases) ++
              Map.keys(@invoice_skips) ++
              ~w(restore_sales_invoice restore_cost_invoice refuse_payment_match restore_payment_match) ++
              ~w(update_sales_invoice_internal_note update_cost_invoice_internal_note
                 update_transaction_internal_note set_analysis_entry_category set_analysis_entry_project_tags
                 copy_sales_invoice_to_draft send_sales_invoice_email)

  @typedoc """
  What a step meets: the split of the money for a link to an invoice, a refusal as a Gettext message
  id, or `:error` when a record cannot be read.
  """
  @type step ::
          {:ok,
           %{
             parts: [{Transaction.t(), Money.t() | nil}],
             left: Money.t() | nil,
             invoice: CostInvoice.t() | SalesInvoice.t()
           }
           | nil}
          | {:error, String.t()}
          | :error

  @doc """
  Puts what it meets in each call's `:step`. A call that links transfers to an invoice also gets a
  `:card` with all the links and unlinks of the card, as pairs of a record and a transfer id: approved
  together, one transfer may pay several invoices and several transfers one invoice.
  """
  @spec follow([map()], Scope.t()) :: [map()]
  def follow(calls, scope) do
    card = %{links: pairs(calls, @invoice_links), unlinks: pairs(calls, @unlinks)}
    records = read_records(calls, scope)
    calls = Enum.map(calls, &{&1, touched(&1.arguments, records, scope)})

    {calls, _records} =
      calls
      |> Enum.with_index()
      |> Enum.map_reduce(records, fn {{call, touched}, index}, records ->
        {step, records} =
          if calls |> Enum.take(index) |> Enum.any?(&clash?(&1, {call, touched})),
            do: {{:error, unforeseeable()}, records},
            else: foretell(call, records)

        call = Map.put(call, :step, step)

        {if(is_map_key(@invoice_links, call.name), do: Map.put(call, :card, card), else: call), records}
      end)

    calls
  end

  defp clash?({earlier, its_records}, {call, records}) do
    (earlier.name not in @followed or call.name not in @followed) and
      not MapSet.disjoint?(its_records, records)
  end

  # A card that cannot be drawn cannot be rejected either, so what the replay did not count on refuses the plan.
  defp foretell(call, records) do
    step(call.name, call.arguments, records)
  rescue
    error ->
      Logger.error("Could not foretell the step #{call.name} of an approval card",
        error_kind: ErrorKind.classify(error)
      )

      {{:error, unforeseeable()}, records}
  end

  defp pairs(calls, names) do
    for %{name: name, arguments: %{"id" => id, "input" => %{"transaction_ids" => ids}}} <- calls,
        is_map_key(names, name) and is_list(ids),
        transaction_id <- ids,
        do: {id, transaction_id}
  end

  # What the steps read and change, by id, and the order the write takes the transfers in. Every id the
  # calls name is looked up, so that no tool has to say which records it touches.
  defp read_records(calls, scope) do
    ids = calls |> Enum.flat_map(&ids(&1.arguments)) |> Enum.uniq()

    transfers =
      read(&Finances.list_transactions(%{ids: ids}, &1), ids, scope,
        load: [
          :unassigned_amount,
          :refunds_amount,
          :cost_invoices_join_assoc,
          :sales_invoices_join_assoc,
          :has_salary?,
          :has_delegation?,
          :has_refunded_transaction?,
          :invoice_matchable?,
          :direction,
          cost_invoices: [:effective_amount_due],
          expected_transactions: [:sales_invoices]
        ],
        query: [sort: [booking_date: :asc, id: :asc]]
      )

    sales =
      read(&Invoicing.list_sales_invoices(%{ids: ids}, &1), ids, scope,
        load: [
          :effective_amount_due,
          :outstanding_amount,
          :given_correction_shares,
          :transactions_join_assoc,
          transactions: [:direction],
          expected_transactions: [:is_fulfilled, :transactions]
        ]
      )

    costs =
      read(&Invoicing.list_cost_invoices(%{ids: ids}, &1), ids, scope,
        load: [
          :effective_amount,
          :effective_amount_due,
          :effective_paid_before_issue,
          :outstanding_amount,
          :original_invoice,
          :transactions,
          :transactions_join_assoc
        ]
      )

    named = [filter: [id: [in: ids]]]

    expected =
      read(&Finances.list_expected_transactions/1, ids, scope,
        load: [:sales_invoices],
        query: named
      )

    trips = read(&Delegations.list_delegations/1, ids, scope, query: named)

    %{
      order: Enum.map(transfers, & &1.id),
      transfers: Map.new(transfers, &{&1.id, &1}),
      sales: Map.new(sales, &{&1.id, &1}),
      cost: Map.new(costs, &{&1.id, &1}),
      expected: Map.new(expected, &{&1.id, &1}),
      trips: Map.new(trips, &{&1.id, &1})
    }
  end

  defp read(_list, [], _scope, _opts), do: []

  defp read(list, _ids, scope, opts) do
    case list.([scope: scope, page: false] ++ opts) do
      {:ok, records} -> records
      # The card then tells that the records cannot be read.
      {:error, %Forbidden{}} -> []
      {:error, error} -> raise Ash.Error.to_error_class(error)
    end
  end

  defp ids(arguments) when is_map(arguments), do: arguments |> Map.values() |> Enum.flat_map(&ids/1)

  defp ids(arguments) when is_list(arguments), do: Enum.flat_map(arguments, &ids/1)

  defp ids(<<_uuid::binary-size(36)>> = argument) do
    case Ecto.UUID.cast(argument) do
      {:ok, id} -> [id]
      :error -> []
    end
  end

  defp ids(_argument), do: []

  # The records two steps may share: ids, the short refs of the inbox's costs, a person with the month of a
  # salary, and a business trip with the part that is paid.
  defp touched(arguments, records, scope) do
    named =
      for id <- ids(arguments),
          kind <- [:transfers, :sales, :cost, :expected, :trips],
          record = records[kind][id] do
        touched_with(kind, record, arguments)
      end

    MapSet.new(List.flatten([refs(arguments), salary(arguments, scope) | named]))
  end

  defp touched_with(:transfers, transfer, _arguments) do
    [
      transfer.id,
      Enum.map(transfer.sales_invoices_join_assoc, & &1.sales_invoice_id),
      Enum.map(transfer.cost_invoices, &[&1.id, ref(&1)]),
      Enum.map(transfer.expected_transactions, &touched_with(:expected, &1, %{})),
      if(transfer.salary_month, do: {transfer.salary_member_id, transfer.salary_month}, else: []),
      if(transfer.delegation_id,
        do: {transfer.delegation_id, to_string(transfer.delegation_payment)},
        else: []
      )
    ]
  end

  # A correction changes what its invoice asks for.
  defp touched_with(:sales, invoice, _arguments), do: Enum.filter([invoice.id, invoice.corrected_invoice_id], & &1)

  defp touched_with(:cost, invoice, _arguments),
    do: for(%{id: id} = invoice <- [invoice, invoice.original_invoice], do: [id, ref(invoice)])

  defp touched_with(:expected, expected, _arguments), do: [expected.id | Enum.map(expected.sales_invoices, & &1.id)]

  defp touched_with(:trips, trip, %{"input" => %{"delegation_payment" => payment}}), do: {trip.id, payment}

  defp touched_with(:trips, trip, _arguments), do: Enum.map(~w(advance settlement), &{trip.id, &1})

  defp refs(%{"input" => %{"refs" => refs}}) when is_list(refs), do: refs
  defp refs(_arguments), do: []

  defp ref(%{id: id}), do: String.slice(id, -8, 8)

  # An older form of the call names the person's account.
  defp salary(%{"input" => %{"salary_month" => month} = input}, scope) when is_binary(month) do
    member_id =
      with nil <- input["salary_member_id"],
           [account] <- ids(input["salary_user_id"]),
           {:ok, [member]} <- Member.list(scope: scope, query: [filter: [user_id: account]]),
           do: member.id

    case Date.from_iso8601(month) do
      {:ok, month} when is_binary(member_id) -> {member_id, month}
      _invalid -> []
    end
  end

  defp salary(_arguments, _scope), do: []

  defp step(name, %{"id" => id, "input" => %{"transaction_ids" => [_ | _] = ids} = input}, records)
       when is_map_key(@links, name) do
    link(@links[name], id, ids, input["amount"], records)
  end

  defp step(name, _arguments, records) when is_map_key(@links, name), do: {:error, records}

  defp step(name, %{"id" => id, "input" => %{"transaction_ids" => [_ | _] = ids}}, records)
       when is_map_key(@unlinks, name) do
    kind = @unlinks[name]

    case transfers(ids, records) do
      {:ok, transfers} ->
        case Enum.reject(transfers, &linked?(&1, kind, id)) do
          [] ->
            {{:ok, nil}, unlink(records, kind, id, transfers)}

          ^transfers ->
            {{:error, gettext_noop("This changes nothing. Reject this proposal.")}, records}

          _some ->
            {{:error, unforeseeable()}, records}
        end

      :error ->
        {:error, records}
    end
  end

  defp step(name, %{"id" => id}, records) when is_map_key(@releases, name) do
    case transfers([id], records) do
      {:ok, [transfer]} ->
        {{:ok, nil}, put_transfer(records, Map.put(transfer, @releases[name], false))}

      :error ->
        {:error, records}
    end
  end

  # These share no record with another step, so what they change matters to none.
  defp step(name, %{"id" => id}, records) when is_map_key(@assignments, name) or name in @transfer_skips do
    with {:ok, [transfer]} <- transfers([id], records),
         :ok <- unmatched(Map.replace(transfer, @assignments[name], false)) do
      {{:ok, nil}, records}
    else
      failure -> {failure, records}
    end
  end

  defp step(name, %{"id" => id}, records) when is_map_key(@invoice_skips, name) do
    kind = @invoice_skips[name]

    if settled?(kind, records[kind][id]),
      do: {{:error, gettext_noop("The invoice is already matched with a payment. Unlink it first.")}, records},
      else: {{:ok, nil}, records}
  end

  defp step("refuse_payment_match", %{"input" => %{"invoice_id" => id, "transaction_id" => transaction_id}}, records) do
    invoice = records.sales[id] || records.cost[id]
    reason = if invoice, do: PaymentMatchRefusal.conflict(invoice, %{id: transaction_id})
    {if(reason, do: {:error, reason}, else: {:ok, nil}), records}
  end

  defp step(_name, _arguments, records), do: {{:ok, nil}, records}

  defp link(:sales, id, ids, amount, records) do
    with {:ok, stated} <- cast_amount(amount),
         {:ok, invoice, transfers} <- linkable(:sales, id, ids, records),
         {:ok, parts, left} <- AssignTransferAmounts.parts(transfers, invoice, stated) do
      {{:ok, %{parts: parts, left: left, invoice: invoice}}, link_sale(records, invoice, parts)}
    else
      failure -> {failure, records}
    end
  end

  defp link(:cost, id, ids, _amount, records) do
    with {:ok, invoice, transfers} <- linkable(:cost, id, ids, records),
         {:ok, parts, left} <- AssignTransferAmounts.parts(transfers, invoice, nil) do
      {{:ok, %{parts: parts, left: left, invoice: invoice}}, link_cost(records, invoice, parts)}
    else
      failure -> {failure, records}
    end
  end

  defp link(:expected, id, ids, _amount, records) do
    case transfers(ids, records) do
      {:ok, transfers} ->
        cond do
          match?(%{bank_account_id: account} when account != nil, records.expected[id]) ->
            {{:error, ExpectedTransaction.kept_by_bank()}, records}

          Enum.any?(transfers, &(matched?(&1) and &1.expected_transactions == [])) ->
            {{:error, gettext_noop("Could not link this transaction to the expected transaction.")}, records}

          true ->
            records =
              change_expected(
                records,
                id,
                &Enum.uniq_by(&1 ++ transfers, fn transfer -> transfer.id end)
              )

            {{:ok, nil},
             change_transfers(records, transfers, fn transfer ->
               %{
                 transfer
                 | expected_transactions: Enum.uniq_by([%{id: id} | transfer.expected_transactions], & &1.id)
               }
             end)}
        end

      failure ->
        {failure, records}
    end
  end

  defp cast_amount(amount) do
    case Ash.Type.cast_input(AshMoney.Types.Money, amount) do
      {:ok, money} -> {:ok, money}
      _invalid -> :error
    end
  end

  # The checks of the write, with its reasons.
  defp linkable(kind, id, ids, records) do
    with {:ok, invoice} <- Map.fetch(records[kind], id),
         {:ok, transfers} <- transfers(ids, records) do
      refusal =
        Invoicing.payment_link_refusal(invoice, transfers) ||
          Invoicing.transactions_link_refusal(ids, transfers)

      if refusal, do: {:error, refusal}, else: {:ok, invoice, transfers}
    end
  end

  defp transfers(ids, records) do
    if Enum.all?(ids, &is_map_key(records.transfers, &1)),
      do: {:ok, for(id <- records.order, id in ids, do: records.transfers[id])},
      else: :error
  end

  defp unforeseeable do
    gettext_noop(
      "This step may not work after the ones before it. Reject this proposal and ask for one change at a time."
    )
  end

  defp unmatched(transfer) do
    if matched?(transfer),
      do: {:error, gettext_noop("The transaction is already matched. Unlink it first.")},
      else: :ok
  end

  defp matched?(transfer) do
    in_invoices?(transfer) or transfer.expected_transactions != [] or transfer.has_salary? or
      transfer.has_delegation? or transfer.has_refunded_transaction?
  end

  defp in_invoices?(transfer), do: transfer.cost_invoices != [] or transfer.sales_invoices_join_assoc != []

  defp linked?(transfer, :sales, id), do: Enum.any?(transfer.sales_invoices_join_assoc, &(&1.sales_invoice_id == id))

  defp linked?(transfer, :cost, id), do: Enum.any?(transfer.cost_invoices, &(&1.id == id))

  defp linked?(transfer, :expected, id), do: Enum.any?(transfer.expected_transactions, &(&1.id == id))

  defp settled?(_kind, nil), do: false

  # A draft without a currency tells no amount, so it is not settled.
  defp settled?(_kind, %{outstanding_amount: %Money{} = left} = invoice),
    do: invoice.transactions != [] and not Money.positive?(left)

  defp settled?(_kind, _invoice), do: false

  defp link_sale(records, %{id: id} = invoice, parts) do
    transfers = Enum.map(parts, fn {transfer, _part} -> transfer end)
    ids = Enum.map(transfers, & &1.id)

    links =
      for {transfer, part} <- parts,
          do: %SalesInvoiceTransaction{
            sales_invoice_id: id,
            transaction_id: transfer.id,
            amount: part
          }

    kept = Enum.reject(invoice.transactions_join_assoc, &(&1.transaction_id in ids))

    records
    |> put_sale(%{with_transfers(invoice, transfers) | transactions_join_assoc: kept ++ links})
    |> change_transfers(transfers, fn transfer ->
      others = Enum.reject(transfer.sales_invoices_join_assoc, &(&1.sales_invoice_id == id))
      own = Enum.filter(links, &(&1.transaction_id == transfer.id))
      %{transfer | sales_invoices_join_assoc: others ++ own}
    end)
  end

  defp link_cost(records, %{id: id} = invoice, parts) do
    transfers = Enum.map(parts, fn {transfer, _part} -> transfer end)
    ids = Enum.map(transfers, & &1.id)

    links =
      for {transfer, part} <- parts,
          do: %CostInvoiceTransaction{
            cost_invoice_id: id,
            transaction_id: transfer.id,
            amount: part
          }

    kept = Enum.reject(invoice.transactions_join_assoc, &(&1.transaction_id in ids))

    records
    |> put_cost(%{with_transfers(invoice, transfers) | transactions_join_assoc: kept ++ links})
    |> change_transfers(transfers, fn transfer ->
      others = Enum.reject(transfer.cost_invoices_join_assoc, &(&1.cost_invoice_id == id))
      own = Enum.filter(links, &(&1.transaction_id == transfer.id))

      %{
        transfer
        | cost_invoices: Enum.uniq_by([invoice | transfer.cost_invoices], & &1.id),
          cost_invoices_join_assoc: others ++ own
      }
    end)
  end

  defp with_transfers(invoice, transfers),
    do: %{invoice | transactions: Enum.uniq_by(invoice.transactions ++ transfers, & &1.id)}

  defp unlink(records, :sales, id, transfers) do
    records =
      case records.sales do
        %{^id => invoice} ->
          put_sale(records, %{
            without_transfers(invoice, transfers)
            | transactions_join_assoc:
                Enum.reject(invoice.transactions_join_assoc, fn link ->
                  Enum.any?(transfers, &(&1.id == link.transaction_id))
                end)
          })

        _unread ->
          records
      end

    change_transfers(records, transfers, fn transfer ->
      %{
        transfer
        | sales_invoices_join_assoc: Enum.reject(transfer.sales_invoices_join_assoc, &(&1.sales_invoice_id == id))
      }
    end)
  end

  defp unlink(records, :cost, id, transfers) do
    records =
      case records.cost do
        %{^id => invoice} ->
          put_cost(records, %{
            without_transfers(invoice, transfers)
            | transactions_join_assoc:
                Enum.reject(invoice.transactions_join_assoc, fn link ->
                  Enum.any?(transfers, &(&1.id == link.transaction_id))
                end)
          })

        _unread ->
          records
      end

    change_transfers(records, transfers, fn transfer ->
      %{
        transfer
        | cost_invoices: Enum.reject(transfer.cost_invoices, &(&1.id == id)),
          cost_invoices_join_assoc: Enum.reject(transfer.cost_invoices_join_assoc, &(&1.cost_invoice_id == id))
      }
    end)
  end

  defp unlink(records, :expected, id, transfers) do
    records
    |> change_expected(id, &without(&1, transfers))
    |> change_transfers(transfers, fn transfer ->
      %{
        transfer
        | expected_transactions: Enum.reject(transfer.expected_transactions, &(&1.id == id))
      }
    end)
  end

  defp without_transfers(invoice, transfers), do: %{invoice | transactions: without(invoice.transactions, transfers)}

  defp without(all, transfers), do: Enum.reject(all, fn %{id: id} -> Enum.any?(transfers, &(&1.id == id)) end)

  # An invoice paid on issue holds the payment it expects, with the transfers that fulfil it.
  defp change_expected(records, id, change) do
    update_in(records, [:sales, Access.values()], fn invoice ->
      %{
        invoice
        | expected_transactions:
            Enum.map(invoice.expected_transactions, fn
              %{id: ^id} = expected ->
                transactions = change.(expected.transactions)
                %{expected | transactions: transactions, is_fulfilled: transactions != []}

              other ->
                other
            end)
      }
    end)
  end

  defp change_transfers(records, transfers, change), do: Enum.reduce(transfers, records, &put_transfer(&2, change.(&1)))

  # As `Transaction` calculates them, from the links the transfer has now.
  defp put_transfer(records, transfer) do
    transfer = %{
      transfer
      | invoice_matchable?: not matched?(transfer) or in_invoices?(transfer),
        unassigned_amount: unassigned_amount(transfer)
    }

    put_in(records.transfers[transfer.id], transfer)
  end

  defp unassigned_amount(transfer) do
    parts = Enum.map(transfer.sales_invoices_join_assoc, & &1.amount)

    if Money.positive?(transfer.amount) and transfer.cost_invoices == [] and
         transfer.expected_transactions == [] and Enum.all?(parts) do
      whole = Enum.reduce(parts, transfer.amount, &Money.sub!(&2, &1))
      if transfer.refunds_amount, do: Money.add!(whole, transfer.refunds_amount), else: whole
    else
      Money.zero(transfer.amount)
    end
  end

  # As `SalesInvoice` and `CostInvoice` calculate it, from the links the invoice has now.
  defp put_sale(records, invoice) do
    left = outstanding_amount(invoice, invoice.expected_transactions)
    put_in(records.sales[invoice.id], %{invoice | outstanding_amount: left})
  end

  defp put_cost(records, invoice),
    do: put_in(records.cost[invoice.id], %{invoice | outstanding_amount: outstanding_amount(invoice, [])})

  # A draft without a currency.
  defp outstanding_amount(%{effective_amount_due: nil}, _expected), do: nil

  defp outstanding_amount(%{effective_amount_due: due} = invoice, expected) do
    parts = Enum.map(invoice.transactions_join_assoc, & &1.amount)

    cond do
      parts == [] and expected == [] ->
        due

      # A correction may have changed the invoice's currency since a link was made.
      expected == [] and
          Enum.all?(parts, &(&1 && &1.currency == due.currency)) ->
        left = Enum.reduce(parts, due, &Money.sub!(&2, &1))
        if Money.negative?(left), do: Money.zero(due), else: left

      true ->
        Money.zero(due)
    end
  end
end
