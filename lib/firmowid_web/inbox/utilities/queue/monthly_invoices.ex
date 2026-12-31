defmodule FirmowidWeb.Inbox.Utilities.Queue.MonthlyInvoices do
  @moduledoc """
  Clients invoiced once in each of the last three months, whose next invoice is due by now.

  Only on a plan without recurring invoices: with them, `Queue.RegularInvoices` proposes a cycle for
  such a client instead. The rhythm comes from the invoices alone: nothing is stored or issued.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceCopy
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Queue.Books
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  require Ash.Query

  @rhythm_months 3

  # What a month may be billed with, besides a pro forma. Only VAT invoices make the rhythm.
  @billing_kinds [:vat, :advance, :settlement]

  # The oldest invoice that can matter: the item shows until the 10th of the month after the
  # invoice is due, which may be a month after the sale, that sale follows three others, and the
  # first of them may have been invoiced a month ahead.
  @read_months @rhythm_months + 3

  @doc """
  One item per client, from the day of the month they are usually invoiced by. A client left out for
  a month has no rhythm any more, so an item removed for good does not come back the next month.
  """
  @spec items(Ash.Scope.t(), Organization.t(), Date.t()) :: [Item.t()]
  def items(scope, organization, today) do
    if PlanCatalog.includes?(organization.billing_plan, :expected_invoices),
      do: [],
      else: due_items(scope, today)
  end

  defp due_items(scope, today) do
    from = today |> Date.beginning_of_month() |> Date.shift(month: -@read_months)
    by_hand = issued_by_hand(scope, from)

    due =
      for {nip, documents} <- documents_by_client(by_hand, scope, from),
          {last, month} <- List.wrap(due_since(documents, today)),
          Enum.any?(by_hand, &(&1.id == last.id)),
          do: {nip, last, month}

    asked = clients_with_pro_forma(due, scope) ++ clients_with_forecast(due, scope)
    months = for {nip, last, month} <- due, nip not in asked, into: %{}, do: {last.id, month}

    months
    |> Map.keys()
    |> with_details(scope)
    |> Enum.map(&item(&1, Map.fetch!(months, &1.id), today))
  end

  # A client whose last invoice came from another program, a store's API or Stripe gets the next one
  # from there too. Only an invoice sent to KSeF from Firmowid has a session, and one issued for a
  # Stripe payment has the payment's id. Read first, as a store may issue thousands a month.
  defp issued_by_hand(scope, from) do
    Invoicing.list_sales_invoices!(%{kind: :vat, submission: :confirmed, date_from: from},
      scope: scope,
      query:
        SalesInvoice
        |> Ash.Query.filter(
          buyer_type == :company and buyer_country == "PL" and is_nil(external_id) and
            (is_nil(ksef_number) or not is_nil(ksef_session_reference_number)) and
            not exists(StripePayment, id == parent(id))
        )
        |> Ash.Query.select([:id]),
      load: [:effective_buyer_id]
    )
  end

  # Every invoice and draft of the clients invoiced by hand, wherever it came from.
  defp documents_by_client(by_hand, scope, from) do
    by_hand
    |> Enum.map(&nip/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> document_ids(scope, from)
    |> list_documents(scope)
    |> Enum.group_by(&nip/1)
  end

  # Found by the number written on the document or on its correction. Their state after corrections
  # is read for these alone: asked of all invoices of a store, it takes the database seconds.
  defp document_ids([], _scope, _from), do: []

  defp document_ids(nips, scope, from) do
    %{documents: true}
    |> Invoicing.list_sales_invoices!(
      scope: scope,
      query:
        SalesInvoice
        |> Ash.Query.filter(
          (is_nil(invoice_number) or issue_date >= ^from) and
            fragment("regexp_replace(upper(?), '[^0-9A-Z]', '', 'g')", buyer_id) in ^written_forms(nips)
        )
        |> Ash.Query.select([:id, :corrected_invoice_id])
    )
    |> Enum.map(&(&1.corrected_invoice_id || &1.id))
    |> Enum.uniq()
  end

  defp list_documents([], _scope), do: []

  defp list_documents(ids, scope) do
    %{ids: ids}
    |> Invoicing.list_sales_invoices!(
      scope: scope,
      query:
        SalesInvoice
        |> Ash.Query.filter(
          buyer_type == :company and buyer_country == "PL" and
            ksef_invoice_kind in ^@billing_kinds and not is_cancelled and is_nil(margin_scheme) and
            (is_nil(invoice_number) or not is_nil(issue_date))
        )
        |> Ash.Query.select([:id, :issue_date, :invoice_number, :ksef_invoice_kind]),
      load: [:effective_sale_date, :effective_buyer_id]
    )
    |> Enum.reject(&is_nil(&1.effective_sale_date))
  end

  # A pro forma issued since the last invoice asks for the month's payment already, and its own
  # item asks for the invoice once it is paid.
  defp clients_with_pro_forma([], _scope), do: []

  defp clients_with_pro_forma(due, scope) do
    nips = for {nip, _last, _month} <- due, do: nip

    issued =
      %{}
      |> Invoicing.list_pro_formas!(
        scope: scope,
        query:
          ProFormaInvoice
          |> Ash.Query.filter(
            is_nil(sales_invoice_id) and buyer_country == "PL" and
              fragment("regexp_replace(upper(?), '[^0-9A-Z]', '', 'g')", buyer_id) in ^written_forms(nips)
          )
          |> Ash.Query.select([:id, :issue_date, :buyer_id])
      )
      |> Enum.group_by(
        &IdentifierNormalization.normalize_tax_id(&1.buyer_id, "PL"),
        & &1.issue_date
      )

    for {nip, last, _month} <- due,
        Enum.any?(issued[nip] || [], &Date.after?(&1, last.issue_date)),
        do: nip
  end

  # Forecasts stay after a move to a plan without recurring invoices, and each asks for its invoice.
  defp clients_with_forecast([], _scope), do: []

  defp clients_with_forecast(_due, scope) do
    %{open: true}
    |> Invoicing.list_expected_invoices!(
      scope: scope,
      page: false,
      query: Ash.Query.select(ExpectedInvoice, [:id, :buyer_id])
    )
    |> Enum.map(&IdentifierNormalization.normalize_tax_id(&1.buyer_id, "PL"))
  end

  # Invoices write a Polish NIP with or without the PL prefix.
  defp written_forms(nips), do: nips ++ Enum.map(nips, &"PL#{&1}")

  defp nip(invoice), do: IdentifierNormalization.normalize_tax_id(invoice.effective_buyer_id, "PL")

  # The client's last invoice and the month the next one is for, once it is due. Months are those of
  # the sale: an invoice issued on the 2nd is often the one for the month before. An invoice for
  # that month or a later one moves the expected month on, so the item leaves; a draft, an advance
  # or a settlement invoice for it settles the month without counting to the rhythm.
  defp due_since(documents, today) do
    {invoices, others} =
      Enum.split_with(
        documents,
        &(&1.ksef_invoice_kind == :vat and not is_nil(&1.invoice_number))
      )

    by_month = Enum.group_by(invoices, &sale_month/1)
    last_month = by_month |> Map.keys() |> Enum.max(Date, fn -> today end)

    case for(back <- 0..(@rhythm_months - 1), do: by_month[Date.shift(last_month, month: -back)]) do
      [[last], [_], [_]] = months ->
        month = Date.shift(last_month, month: 1)
        due_on = months |> List.flatten() |> usual_day(month)

        if Date.beginning_of_month(due_on) in [
             Date.beginning_of_month(today),
             Item.closing_month(today)
           ] and
             not Date.before?(today, due_on) and
             Enum.all?(others, &Date.before?(sale_month(&1), month)),
           do: {last, month}

      _no_rhythm ->
        nil
    end
  end

  defp sale_month(document), do: Date.beginning_of_month(document.effective_sale_date)

  # The latest day the client was invoiced on, as many months after the sale as they usually are:
  # the middle one of the three, so that one invoice issued late does not put the next one off.
  defp usual_day(invoices, month) do
    months_later = &months_between(&1.effective_sale_date, &1.issue_date)

    [_, usually_later, _] = invoices |> Enum.map(months_later) |> Enum.sort()

    day =
      Enum.max(
        for invoice <- invoices,
            months_later.(invoice) == usually_later,
            do: invoice.issue_date.day
      )

    issue_month = Date.shift(month, month: usually_later)
    %{issue_month | day: min(day, Date.days_in_month(issue_month))}
  end

  defp months_between(from, to), do: (to.year - from.year) * 12 + to.month - from.month

  defp with_details([], _scope), do: []

  defp with_details(ids, scope) do
    Invoicing.list_sales_invoices!(%{ids: ids},
      scope: scope,
      load: [
        :effective_due_date,
        :effective_amount_due,
        :effective_buyer_display_name_label,
        :effective_sale_date,
        effective_snapshot: {%{}, [sales_invoice_items: [:name, :quantity]]}
      ]
    )
  end

  # The same day a month later, and the last day of a month after the last one. Without it a copy
  # made early in the next month would get that month's date, and this month would stay empty.
  defp next_sale_date(date) do
    next = Date.shift(date, month: 1)
    if date == Date.end_of_month(date), do: Date.end_of_month(next), else: next
  end

  defp item(last, month, today) do
    # The copy starts from the state after corrections, so the item shows the lines it takes.
    copied = last.effective_snapshot
    lines = Enum.reject(copied.sales_invoice_items, &SalesInvoiceCopy.removed?/1)
    sheet = Books.invoice_sheet(%{last | sales_invoice_items: lines}, nil)
    sale_date = next_sale_date(last.effective_sale_date)

    %{
      # Every member may read the ids of items put aside, so the client's NIP is not in it.
      id: "monthly-invoice-#{last.id}-#{month}",
      # In its first ten days a month still closes the previous one, and this may be its own invoice.
      section: if(Date.after?(month, Item.closing_month(today)), do: :soon, else: :month),
      category: :sales,
      side: :sales,
      icon: "file-clock",
      title:
        gettext("No monthly invoice for %{month} yet",
          month: TimeFormatter.format_date(month, "LLLL")
        ),
      context: nil,
      person: sheet.party,
      invoice: sheet,
      note:
        gettext(
          "The new invoice will be a copy of this one, with the sale date %{date}. Check the month in the item names.",
          date: TimeFormatter.format_date(sale_date)
        ),
      not_this: gettext("There will be no invoice"),
      action: pgettext("inbox item, a copy of the last invoice", "Prepare"),
      href:
        InvoicingNavigation.sales_invoice_creator_path(%{
          skopiuj: copied.id,
          data_sprzedazy: Date.to_iso8601(sale_date)
        })
    }
  end
end
