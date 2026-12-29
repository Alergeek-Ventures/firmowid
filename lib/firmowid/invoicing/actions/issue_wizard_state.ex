defmodule Firmowid.Invoicing.Actions.IssueWizardState do
  @moduledoc "Adapts ephemeral browser wizard fields to shared invoice preview and issuance actions."
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Types.ExpectedInvoiceInput
  alias Firmowid.Invoicing.Types.ProFormaInput
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.LocalDate

  require Logger

  @invoice_fields [
    :counterparty_id,
    :buyer_type,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_pesel,
    :buyer_display_name,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_other_tax_id,
    :buyer_email,
    :buyer_phone,
    :buyer_description,
    :invoice_type,
    :ksef_invoice_kind,
    :is_reverse_charge,
    :is_cash_account,
    :currency,
    :seller_account_number,
    :sale_date,
    :due_date,
    :payment_method,
    :vat_exemption_type,
    :vat_exemption_basis,
    :invoice_note,
    :internal_note
  ]

  @impl true
  def run(input, action_opts, context) do
    opts = Ash.Context.to_opts(context)

    with {:ok, state} <- Ash.get(WizardState, input.arguments.state_id, opts),
         {:ok, state} <- Ash.load(state, [:items], opts) do
      cond do
        action_opts[:pro_forma?] ->
          with {:ok, pro_forma} <- issue_pro_forma(state, input.arguments, opts) do
            discard_state(state, opts)
            {:ok, pro_forma}
          end

        action_opts[:preview?] ->
          preview(state, input.arguments, opts)

        true ->
          with {:ok, invoice} <- issue_and_link(state, input.arguments, opts) do
            discard_state(state, opts)
            {:ok, invoice}
          end
      end
    end
  end

  defp issue_and_link(%{pro_forma_id: nil, expected_invoice_id: nil, repeat_rhythm: nil} = state, arguments, opts),
    do: issue(state, arguments, opts)

  # All or nothing: an invoice left without its link would let its source get a second one, and one
  # without its cycle would not repeat.
  defp issue_and_link(state, arguments, opts) do
    opts =
      Keyword.update(
        opts,
        :context,
        %{warn_on_transaction_hooks?: false},
        &Map.put(&1, :warn_on_transaction_hooks?, false)
      )

    Ash.transact(
      [SalesInvoice, ProFormaInvoice, ExpectedInvoice, RecurringInvoice],
      fn ->
        with :ok <- ensure_transfer_pending(state.transaction_id, opts),
             {:ok, invoice} <- issue(state, arguments, opts),
             {:ok, _invoice} <- connect_transfer(invoice, state.transaction_id, opts),
             {:ok, _source} <- link_source(state, invoice, opts),
             {:ok, _cycle} <- start_cycle(state, invoice, arguments, opts) do
          # `Ash.transact/3` wraps it in an ok tuple.
          invoice
        end
      end,
      tenant: state.organization_id
    )
  end

  defp link_source(%{pro_forma_id: nil, expected_invoice_id: nil}, _invoice, _opts), do: {:ok, nil}

  defp link_source(%{expected_invoice_id: nil} = state, invoice, opts) do
    with {:ok, pro_forma} <- Invoicing.get_pro_forma(state.pro_forma_id, opts),
         do: Invoicing.link_pro_forma_invoice(pro_forma, %{sales_invoice_id: invoice.id}, opts)
  end

  defp link_source(state, invoice, opts) do
    with {:ok, expected} <- Invoicing.get_expected_invoice(state.expected_invoice_id, opts),
         do:
           Invoicing.link_expected_invoice(
             expected,
             %{sales_invoice_id: invoice.id, issued_automatically: false},
             opts
           )
  end

  # Only an ordinary invoice repeats, and one made from a forecast already has its plan.
  defp start_cycle(
         %{repeat_rhythm: rhythm, ksef_invoice_kind: :vat, expected_invoice_id: nil} = state,
         invoice,
         arguments,
         opts
       )
       when not is_nil(rhythm) do
    today = LocalDate.today()

    pattern =
      state
      |> invoice_attributes(arguments)
      |> Map.take(ExpectedInvoiceInput.fields())
      |> Map.merge(%{issue_date: today, payment_days: max(Date.diff(state.due_date, today), 0)})
      |> Map.put(:sales_invoice_items, Enum.map(items(state), &pattern_item(&1, state, today)))

    Invoicing.start_recurring_invoice(
      pattern,
      invoice.id,
      %{
        rhythm: rhythm,
        issue_day: state.repeat_day || today.day,
        ends_on: state.repeat_until,
        automatic: state.repeat_automatically
      },
      opts
    )
  end

  defp start_cycle(_single, _invoice, _arguments, _opts), do: {:ok, nil}

  defp pattern_item(item, %{repeat_moves_month: true}, today), do: %{item | name: MonthInName.mark(item.name, today)}

  defp pattern_item(item, _state, _today), do: item

  # Hours may pass between choosing the transfer and issuing the invoice, and the link itself accepts
  # a transfer that already pays another invoice. One matched between this check and the link is not
  # caught, as in the inbox: a lock held while the invoice is numbered could deadlock with others.
  defp ensure_transfer_pending(nil, _opts), do: :ok

  defp ensure_transfer_pending(transaction_id, opts) do
    case Finances.list_transactions!(%{ids: [transaction_id], reconciliation: :pending}, opts) do
      [_pending] ->
        :ok

      [] ->
        error =
          InvalidAttribute.exception(
            field: :transaction_id,
            message:
              gettext_noop(
                "The transfer that paid the pro forma has been matched or skipped in the meantime, so the invoice was not issued. Create the invoice from the pro forma again."
              )
          )

        {:error, Ash.Error.Invalid.exception(errors: [error])}
    end
  end

  defp connect_transfer(invoice, nil, _opts), do: {:ok, invoice}

  # The transfer paid the pro forma, also when the invoice made from it is an advance invoice, whose
  # payment is expected from the moment it is issued.
  defp connect_transfer(invoice, transaction_id, opts) do
    opts = Keyword.put(opts, :private_arguments, %{known_payment?: true})
    Invoicing.connect_sales_invoice_transactions(invoice, [transaction_id], opts)
  end

  defp issue(state, arguments, opts) do
    attrs = invoice_attributes(state, arguments)

    if arguments.draft do
      Invoicing.draft_sales_invoice(%{input: attrs}, opts)
    else
      Invoicing.issue_sales_invoice(
        %{input: attrs, outside_ksef: arguments.outside_ksef},
        Keyword.update(opts, :context, %{analytics_source: :wizard}, fn context ->
          Map.put(context, :analytics_source, :wizard)
        end)
      )
    end
  end

  defp issue_pro_forma(state, %{number: number, should_send_email: should_send_email}, opts) do
    with {:ok, document} <- preview_pro_forma(state, opts) do
      %{document | invoice_number: String.trim(number)}
      |> Document.attributes()
      |> Map.put(:should_send_email, should_send_email)
      |> Invoicing.issue_pro_forma(opts)
    end
  end

  defp preview(%{ksef_invoice_kind: :pro_forma} = state, arguments, opts) do
    with {:ok, document} <- preview_pro_forma(state, opts) do
      {:ok, %{document | invoice_number: arguments[:invoice_number]}}
    end
  end

  defp preview(state, arguments, opts),
    do: Invoicing.preview_sales_invoice(%{invoice: invoice_attributes(state, arguments)}, opts)

  defp preview_pro_forma(state, opts) do
    data =
      state
      |> invoice_attributes(%{should_send_emails: false})
      |> Map.take(ProFormaInput.fields())

    Invoicing.preview_pro_forma(%{pro_forma: data}, opts)
  end

  # The invoice is already committed. Failing here would invite issuing it a second time.
  defp discard_state(state, opts) do
    case WizardState.destroy(state, opts) do
      :ok ->
        :ok

      {:error, error} ->
        Logger.warning("Issued invoice left its browser wizard state behind",
          organization_id: state.organization_id,
          error_kind: Firmowid.ErrorKind.classify(error)
        )
    end
  end

  defp items(state) do
    state.items
    |> Enum.sort_by(& &1.index)
    |> Enum.with_index()
    |> Enum.map(fn {item, index} ->
      item
      |> Map.take([:name, :quantity, :unit, :unit_price, :discount, :vat_rate])
      |> Map.put(:index, index)
    end)
  end

  # A repeated invoice may already name its month with a mark, which belongs only in the pattern.
  defp invoice_items(%{repeat_rhythm: nil} = state), do: items(state)

  defp invoice_items(state) do
    today = LocalDate.today()
    for item <- items(state), do: %{item | name: MonthInName.fill(item.name, today)}
  end

  defp invoice_attributes(state, arguments) do
    settlement_entries =
      Enum.map(state.settlement_entries, &Map.take(&1, [:kind, :amount, :reason]))

    state
    |> Map.take(@invoice_fields)
    |> Map.put(:sales_invoice_items, invoice_items(state))
    |> Map.put(:settlement_entries, settlement_entries)
    |> Map.put(:third_parties, state.third_parties)
    |> Map.put(:invoice_number, Map.get(arguments, :invoice_number))
    |> Map.put(:should_send_emails, arguments.should_send_emails)
  end
end
