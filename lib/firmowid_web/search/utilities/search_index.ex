defmodule FirmowidWeb.Search.Utilities.SearchIndex do
  @moduledoc """
  The records the shared search finds and how a typed phrase matches them.

  Each kind of record is read whole once, when the search opens, into light maps that carry what
  their row shows and one normalized text. Typing then only filters those texts in memory, the
  same way for every kind, instead of reading the database at each pause.
  """

  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Project
  alias FirmowidWeb.DesignSystem.Components.InvoicingBadges
  alias FirmowidWeb.Inbox.Utilities.Navigation, as: InboxNavigation
  alias FirmowidWeb.Invoicing.Utilities.BankBadges
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation

  @type kind :: :sales | :costs | :transactions | :counterparties | :projects | :team
  @type badge ::
          {:invoice, String.t()}
          | {:bank, String.t()}
          | {:expected, String.t()}
          | :expected_invoice
          | {:icon, String.t()}
  @type entry :: %{
          id: String.t(),
          title: String.t() | nil,
          detail: String.t(),
          date: Date.t() | nil,
          amount: Money.t() | nil,
          archived?: boolean(),
          status: :pending | :matched | :skipped | nil,
          linkable?: boolean(),
          badge: badge(),
          path: String.t(),
          text: String.t()
        }

  # As on the lists: an invoice without an issue date belongs to no month, so they leave it out.
  @dated [issue_date: [is_nil: false]]
  @transaction_loads [:bank_account, :counterparty_display_name, :signed_amount]

  @doc "The kinds of records the member may search, those of the pages their role opens."
  @spec kinds(Ash.Scope.t()) :: [kind()]
  def kinds(scope) do
    pages = scope.actor.member.role |> InboxNavigation.for_role(false, false) |> Enum.map(& &1.id)

    Enum.filter([:sales, :costs, :transactions, :counterparties, :projects, :team], fn
      :sales -> :invoices in pages
      :costs -> Ash.can?({CostInvoice, :list}, scope)
      kind -> kind in pages
    end)
  end

  @doc "Whether the kind is made of dated documents, newest first, rather than of names."
  @spec dated?(kind()) :: boolean()
  def dated?(kind), do: kind in [:sales, :costs, :transactions]

  @doc "Reads every record of the kind: documents from the newest, the rest by name, archived last."
  @spec read(kind(), Ash.Scope.t()) :: [entry()]
  def read(kind, scope) do
    records = kind |> list(scope) |> Enum.map(&record/1)

    if dated?(kind),
      do: records |> Enum.sort_by(& &1.date, {:desc, Date}) |> forecasts_last(),
      else: Enum.sort_by(records, &{&1.archived?, normalize(&1.title || "")})
  end

  # Their later dates would push the issued invoices off the short list of results.
  defp forecasts_last(records), do: Enum.sort_by(records, &(&1.badge == :expected_invoice))

  @doc "Reads the one transaction, for the choice of the invoice it paid."
  @spec read_transaction(String.t(), Ash.Scope.t()) :: entry()
  def read_transaction(id, scope), do: id |> Finances.get_transaction!(load: @transaction_loads, scope: scope) |> record()

  @doc """
  Keeps the records whose text contains every word of the phrase, regardless of case and
  diacritics. An empty phrase keeps every record.
  """
  @spec filter([entry()], String.t()) :: [entry()]
  def filter(records, phrase) do
    words = words(phrase)

    Enum.filter(records, &has_words?(&1.text, words))
  end

  @doc """
  Narrows the list of a page to the records that match the phrase as they would in the shared
  search. An empty phrase keeps every record.
  """
  @spec narrow([struct()], String.t()) :: [struct()]
  def narrow(records, phrase) do
    case words(phrase) do
      [] -> records
      words -> Enum.filter(records, &has_words?(text(&1), words))
    end
  end

  defp words(phrase), do: phrase |> normalize() |> String.split()

  defp has_words?(text, words), do: Enum.all?(words, &String.contains?(text, &1))

  # What a phrase is matched against: what the record's row shows and the other numbers and
  # names it goes by.
  defp text(record), do: record |> texts() |> Enum.reject(&is_nil/1) |> Enum.join(" ") |> normalize()

  defp texts(%SalesInvoice{} = invoice) do
    [
      invoice.effective_buyer_display_name_label,
      invoice.invoice_number,
      amount_text(invoice.effective_amount),
      invoice.pro_forma && invoice.pro_forma.number
    ] ++
      Enum.map(invoice.sales_invoice_items, & &1.name) ++
      Enum.map(invoice.corrections, & &1.invoice_number)
  end

  defp texts(%ProFormaInvoice{} = pro_forma) do
    [pro_forma.buyer_display_name_label, pro_forma.number, amount_text(pro_forma.amount)] ++
      Enum.map(pro_forma.items, & &1.name)
  end

  defp texts(%ExpectedInvoice{} = expected) do
    [expected.buyer_display_name_label, amount_text(expected.amount)] ++
      Enum.map(expected.items, & &1.name)
  end

  defp texts(%CostInvoice{} = invoice) do
    [
      invoice.effective_seller_display_name,
      invoice.seller,
      invoice.invoice_identifier,
      invoice.description,
      amount_text(invoice.effective_amount)
    ] ++ Enum.map(invoice.correction_invoices, & &1.invoice_identifier)
  end

  defp texts(%Transaction{} = transaction) do
    [
      transaction.counterparty_display_name,
      transaction.remittance_information_unstructured,
      amount_text(transaction.signed_amount)
    ]
  end

  defp texts(%ExpectedTransaction{} = transaction),
    do: [transaction.counterparty_name, transaction.description, amount_text(transaction.amount)]

  defp texts(%Counterparty{} = counterparty) do
    [
      counterparty.display_label,
      counterparty.full_name,
      counterparty.tax_id,
      counterparty.email
    ]
  end

  defp texts(%Project{} = project), do: [project.name, project.counterparty && project.counterparty.display_label]

  defp texts(%Member{} = member), do: [member.display_name, member.user && to_string(member.user.email)]

  defp list(:sales, scope) do
    invoices =
      Invoicing.list_sales_invoices!(%{},
        load: [
          :effective_amount,
          :effective_amount_due,
          :effective_buyer_display_name_label,
          :is_paid_on_issue,
          :is_paid_advance_correction,
          :reconciliation_status,
          :sales_invoice_items,
          :corrections,
          :pro_forma
        ],
        query: [filter: @dated],
        scope: scope
      )

    # Once an invoice is made from a pro forma, the invoice carries its number.
    pro_formas =
      Invoicing.list_pro_formas!(%{},
        load: [:buyer_display_name_label],
        query: [filter: [sales_invoice_id: [is_nil: true]]],
        scope: scope
      )

    # A skipped one is on no list, so it is found here to be restored.
    expected_invoices =
      Invoicing.list_expected_invoices!(%{},
        load: [:buyer_display_name_label],
        query: [filter: [sales_invoice_id: [is_nil: true]]],
        scope: scope
      )

    invoices ++ pro_formas ++ expected_invoices
  end

  defp list(:costs, scope) do
    Invoicing.list_cost_invoices!(%{merge_corrections: true},
      load: [
        :effective_amount,
        :effective_seller_display_name,
        :correction_invoices,
        :reconciliation_status
      ],
      query: [filter: @dated],
      scope: scope
    )
  end

  defp list(:transactions, scope) do
    Finances.list_transactions!(%{},
      load: @transaction_loads,
      scope: scope
    ) ++ Finances.list_expected_transactions!(%{fulfilled: false}, scope: scope)
  end

  defp list(:counterparties, scope),
    do: Invoicing.list_counterparties!(%{status: :all}, load: [:display_label], scope: scope)

  defp list(:projects, scope), do: Timetracker.list_projects!(%{}, load: [counterparty: [:display_label]], scope: scope)

  defp list(:team, scope), do: Core.list_management_members!(%{}, load: [:display_name, :user], scope: scope)

  defp record(%SalesInvoice{} = invoice) do
    items = Enum.map_join(invoice.sales_invoice_items, ", ", & &1.name)

    build(invoice,
      title: invoice.effective_buyer_display_name_label,
      detail: detail([invoice.invoice_number, items]),
      date: invoice.issue_date,
      amount: invoice.effective_amount,
      badge: {:invoice, InvoicingBadges.invoice_source_badge_variant(invoice)},
      path: InvoicingNavigation.sales_invoice_show_path(invoice),
      status: invoice.reconciliation_status,
      linkable?: receivable?(invoice)
    )
  end

  defp record(%ProFormaInvoice{} = pro_forma) do
    build(pro_forma,
      title: pro_forma.buyer_display_name_label,
      detail: detail([pro_forma.number, Enum.map_join(pro_forma.items, ", ", & &1.name)]),
      date: pro_forma.issue_date,
      amount: pro_forma.amount,
      badge: {:invoice, "pro_forma"},
      path: InvoicingNavigation.pro_forma_show_path(pro_forma),
      linkable?: false
    )
  end

  defp record(%ExpectedInvoice{} = expected) do
    build(expected,
      title: expected.buyer_display_name_label,
      detail: detail(Enum.map(expected.items, & &1.name)),
      date: expected.issue_date,
      amount: expected.amount,
      badge: :expected_invoice,
      path: InvoicingNavigation.expected_invoice_show_path(expected),
      status: if(expected.skipped_at, do: :skipped),
      linkable?: false
    )
  end

  defp record(%CostInvoice{} = invoice) do
    build(invoice,
      title: invoice.effective_seller_display_name,
      detail: detail([invoice.invoice_identifier, invoice.description]),
      date: invoice.issue_date,
      amount: invoice.effective_amount,
      badge: {:invoice, InvoicingBadges.invoice_source_badge_variant(invoice)},
      path: InvoicingNavigation.cost_invoice_show_path(invoice),
      status: invoice.reconciliation_status,
      linkable?: not CostInvoice.awaits_overpayment_refund?(invoice)
    )
  end

  defp record(%Transaction{} = transaction) do
    build(transaction,
      title: transaction.counterparty_display_name,
      detail: detail([transaction.remittance_information_unstructured]),
      date: transaction.booking_date,
      amount: transaction.signed_amount,
      badge: {:bank, BankBadges.badge_for_institution(transaction)},
      path: InvoicingNavigation.transaction_show_path(transaction)
    )
  end

  # An expected transaction has no page of its own; the list opens at its month.
  defp record(%ExpectedTransaction{} = transaction) do
    build(transaction,
      title: transaction.counterparty_name,
      detail: detail([transaction.description]),
      date: transaction.date,
      amount: transaction.amount,
      # One edited to zero keeps the side of what Firmowid had calculated.
      badge:
        {:expected,
         if(Money.negative?(transaction.automatic_amount || transaction.amount),
           do: "expense",
           else: "income"
         )},
      path:
        InvoicingNavigation.invoicing_index_path(%{
          month: transaction.date,
          filter: :transactions,
          subfilter: nil
        })
    )
  end

  defp record(%Counterparty{} = counterparty) do
    build(counterparty,
      title: counterparty.display_label,
      detail: detail([counterparty.tax_id, counterparty.email]),
      archived?: counterparty.archived_at != nil,
      badge: {:icon, "company"},
      path: ManagementNavigation.counterparty_path(counterparty.id)
    )
  end

  defp record(%Project{} = project) do
    build(project,
      title: project.name,
      detail: detail([project.counterparty && project.counterparty.display_label]),
      archived?: project.archived_at != nil,
      badge: {:icon, "projekty"},
      path: ManagementNavigation.project_path(project.id)
    )
  end

  defp record(%Member{} = member) do
    build(member,
      title: member.display_name,
      detail: detail([member.user && to_string(member.user.email)]),
      archived?: member.archived_at != nil,
      badge: {:icon, "user"},
      path: ManagementNavigation.employee_path(member.id)
    )
  end

  # An issued invoice the buyer pays by a transfer, also one paid already. The payment of one paid on
  # issue belongs to its expected payment, and a cancelled one, or one that owes the buyer, asks for none.
  defp receivable?(%SalesInvoice{} = invoice) do
    invoice.invoice_number != nil and not SalesInvoice.states_payment?(invoice) and
      Money.positive?(invoice.effective_amount_due)
  end

  defp build(source, fields) do
    Map.merge(
      %{
        id: source.id,
        date: nil,
        amount: nil,
        archived?: false,
        status: nil,
        linkable?: true,
        text: text(source)
      },
      Map.new(fields)
    )
  end

  defp detail(parts), do: parts |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")

  defp amount_text(nil), do: nil

  defp amount_text(%Money{} = amount) do
    number = amount |> Money.to_decimal() |> Decimal.round(2) |> Decimal.to_string(:normal)
    "#{number} #{currency_text(Money.to_currency_code(amount))}"
  end

  # The amounts in the rows end with "zł"; other symbols, such as "€", normalize to their codes.
  defp currency_text(:PLN), do: "PLN zł"
  defp currency_text(currency), do: to_string(currency)

  # Amounts are written with a dot above, and typed with a comma. The words of "1 230,50" are
  # both in "1230.50", so the space between thousands needs no rule of its own.
  defp normalize(text) do
    text
    |> AnyAscii.transliterate()
    |> IO.iodata_to_binary()
    |> String.downcase()
    |> String.replace(~r/(?<=\d),(?=\d)/, ".")
  end
end
