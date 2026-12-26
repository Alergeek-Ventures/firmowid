# credo:disable-for-this-file Credo.Check.Readability.Specs
defmodule Firmowid.Seeds.Helpers do
  @moduledoc """
  Shared helpers for seed scripts: date utilities, idempotent insert helpers,
  and common data (Biuro Cyfrowe seller info).

  Finance-related helpers use `Ash.Seed` which bypasses actions/validations
  and writes directly to the data layer — ideal for deterministic seed data.
  """

  alias Firmowid.Blobs.Blob
  alias Firmowid.Core.Member, as: CoreMember
  alias Firmowid.Events.Event
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.Requisition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.S3Client
  alias Firmowid.Taxes.Partner
  alias Firmowid.Taxes.TaxYear

  require Ash.Query

  @seed_actor %Firmowid.Core.User{
    id: "00000000-0000-0000-0000-000000000000",
    member: %CoreMember{role: :admin}
  }

  @string_key_to_atom %{
    "invoice_type" => :invoice_type,
    "issue_date" => :issue_date,
    "sale_date" => :sale_date,
    "due_date" => :due_date,
    "currency" => :currency,
    "buyer_display_name" => :buyer_display_name,
    "buyer_full_name" => :buyer_full_name,
    "buyer_address" => :buyer_address,
    "buyer_country" => :buyer_country,
    "buyer_id" => :buyer_id,
    "buyer_type" => :buyer_type,
    "payment_method" => :payment_method,
    "is_reverse_charge" => :is_reverse_charge,
    "is_cash_account" => :is_cash_account,
    "counterparty_id" => :counterparty_id,
    "invoice_number" => :invoice_number,
    "seller_display_name" => :seller_display_name,
    "seller_address" => :seller_address,
    "seller_nip" => :seller_nip,
    "seller_account_number" => :seller_account_number,
    "name" => :name,
    "quantity" => :quantity,
    "unit" => :unit,
    "unit_price" => :unit_price,
    "vat_rate" => :vat_rate
  }

  # A minimal valid single-page blank PDF used as placeholder content for seed blobs.
  # Each xref entry must be exactly 20 bytes (including the trailing \r\n).
  @minimal_pdf IO.iodata_to_binary([
                 "%PDF-1.4\n",
                 "1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n",
                 "2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n",
                 "3 0 obj<</Type/Page/MediaBox[0 0 612 792]/Parent 2 0 R/Resources<<>>>>endobj\n",
                 "xref\n0 4\n",
                 "0000000000 65535 f \r\n",
                 "0000000009 00000 n \r\n",
                 "0000000058 00000 n \r\n",
                 "0000000115 00000 n \r\n",
                 "trailer<</Size 4/Root 1 0 R>>\n",
                 "startxref\n206\n",
                 "%%EOF\n"
               ])

  # ---------------------------------------------------------------------------
  # Date helpers — all seed dates are relative to today so the dashboard
  # always shows data in the current month and the two preceding months.
  # ---------------------------------------------------------------------------

  def today, do: Date.utc_today()

  def date_this_month(day) do
    t = today()
    Date.new!(t.year, t.month, min(day, Date.days_in_month(t)))
  end

  def months_ago(months) do
    Date.shift(today(), month: -months)
  end

  def date_months_ago(months, day) do
    ref = months_ago(months)
    Date.new!(ref.year, ref.month, min(day, Date.days_in_month(ref)))
  end

  def month_prefix(months_back) do
    d = if months_back == 0, do: today(), else: months_ago(months_back)
    "#{String.pad_leading("#{d.month}", 2, "0")}/#{d.year}"
  end

  # ---------------------------------------------------------------------------
  # Biuro Cyfrowe seller info — shared across all sales invoices
  # ---------------------------------------------------------------------------

  def bc_seller_info do
    %{
      "seller_display_name" => "Biuro Cyfrowe sp. z o.o.",
      "seller_address" => "ul. Marszałkowska 11/4, 00-624 Warszawa",
      "seller_nip" => "6161525811",
      "seller_account_number" => "PL97105000997603123456789012"
    }
  end

  def seed_member!(user_id, org_id, role, attrs \\ %{}) do
    query = Ash.Query.filter(CoreMember, user_id == ^user_id)
    attrs = Map.put(attrs, :role, role)

    case Ash.read_one!(query, authorize?: false, tenant: org_id) do
      nil ->
        Ash.Seed.seed!(CoreMember, Map.merge(attrs, %{user_id: user_id, organization_id: org_id}), tenant: org_id)

      member ->
        Ash.Seed.update!(member, attrs)
    end
  end

  # ---------------------------------------------------------------------------
  # Tax seed helpers — Ash.Seed (bypasses actions, goes to data layer)
  # ---------------------------------------------------------------------------

  # Creates the organization's tax year for the current calendar year (or the `:year` given)
  # together with its partners, unless the year is already saved (past years keep theirs).
  def seed_tax_year!(org_id, attrs, partners \\ []) do
    year = Map.get(attrs, :year, today().year)
    query = Ash.Query.filter(TaxYear, year == ^year)

    case Ash.read_one!(query, tenant: org_id, actor: @seed_actor, authorize?: false) do
      nil ->
        tax_year =
          Ash.Seed.seed!(
            TaxYear,
            Map.merge(attrs, %{year: year, organization_id: org_id}),
            tenant: org_id
          )

        Enum.each(partners, fn partner ->
          Ash.Seed.seed!(
            Partner,
            Map.merge(partner, %{tax_year_id: tax_year.id, organization_id: org_id}),
            tenant: org_id
          )
        end)

        tax_year

      tax_year ->
        tax_year
    end
  end

  # The 23% VAT contained in a gross amount, rounded to grosz.
  def vat_from_gross(gross) do
    gross
    |> normalize_decimal()
    |> Decimal.abs()
    |> Decimal.mult(Decimal.new(23))
    |> Decimal.div(Decimal.new(123))
    |> Decimal.round(2)
  end

  # ---------------------------------------------------------------------------
  # Finance seed helpers — Ash.Seed (bypasses actions, goes to data layer)
  # ---------------------------------------------------------------------------

  @doc "A bank consent given a month ago. One left pending is rejected within an hour, which stops its accounts."
  def valid_consent do
    %{status: :accepted, access_expires_at: DateTime.shift(DateTime.utc_now(:second), day: 60)}
  end

  def seed_requisition!(id, org_id, attrs \\ %{}) do
    Ash.Seed.upsert!(
      Requisition,
      Map.merge(%{id: id, organization_id: org_id}, attrs),
      identity: :unique_id,
      tenant: org_id
    )
  end

  @doc "A connected account was fetched just now, so its transactions are complete, unless `synced_at` says otherwise."
  def seed_bank_account!(attrs, org_id, synced_at \\ DateTime.utc_now()) do
    attrs = Map.put(attrs, :organization_id, org_id)
    iban = Map.fetch!(attrs, :iban)
    currency = Map.fetch!(attrs, :currency)

    # Ash.Seed.upsert! does not expand attribute-tenant identity keys;
    # serial seed execution makes this read/write workaround appropriate.
    query = Ash.Query.filter(BankAccount, iban == ^iban and currency == ^currency)

    case Ash.read_one!(query, actor: @seed_actor, tenant: org_id) do
      nil -> BankAccount |> Ash.Seed.seed!(attrs, tenant: org_id) |> seed_bank_sync!(synced_at)
      bank_account -> Ash.Seed.update!(bank_account, attrs, tenant: org_id)
    end
  end

  defp seed_bank_sync!(%{gocardless_id: nil} = bank_account, _synced_at), do: bank_account

  defp seed_bank_sync!(bank_account, synced_at) do
    Ash.Seed.seed!(Event, %{
      organization_id: bank_account.organization_id,
      record_id: bank_account.id,
      resource: BankAccount,
      action: :sync_from_gocardless,
      action_type: :update,
      occurred_at: synced_at,
      data: %{},
      metadata: %{}
    })

    bank_account
  end

  def seed_transaction!(attrs, org_id) do
    Ash.Seed.upsert!(
      Transaction,
      attrs
      |> normalize_transaction_dates()
      |> normalize_transaction_money()
      |> Map.put(:organization_id, org_id),
      identity: :unique_internal_tx_per_account,
      tenant: org_id
    )
  end

  def money!(currency, amount), do: Money.new!(currency, normalize_decimal(amount))

  defp normalize_transaction_dates(attrs) do
    booking_date = Map.get(attrs, :booking_date)
    value_date = Map.get(attrs, :value_date)

    attrs
    |> maybe_put_date(:booking_date, booking_date || value_date)
    |> maybe_put_date(:value_date, value_date || booking_date)
  end

  defp maybe_put_date(attrs, _field, nil), do: attrs

  defp maybe_put_date(attrs, field, value) do
    case Map.get(attrs, field) do
      nil -> Map.put(attrs, field, value)
      _present -> attrs
    end
  end

  defp normalize_transaction_money(attrs) do
    case Map.get(attrs, :amount) do
      %Money{} -> attrs
      {currency, amount} -> Map.put(attrs, :amount, money!(currency, amount))
      %{currency: currency, amount: amount} -> Map.put(attrs, :amount, money!(currency, amount))
      nil -> attrs
      _ -> attrs
    end
  end

  defp normalize_decimal(%Decimal{} = value), do: value
  defp normalize_decimal(value) when is_integer(value), do: Decimal.new(value)
  defp normalize_decimal(value) when is_float(value), do: Decimal.from_float(value)
  defp normalize_decimal(value) when is_binary(value), do: Decimal.new(value)
  defp normalize_decimal(_), do: nil

  # ---------------------------------------------------------------------------
  # Invoice seed helpers — Ash.Seed (bypasses actions, goes to data layer)
  # ---------------------------------------------------------------------------

  # Issued invoices always reach KSeF, so a seeded issued invoice carries a
  # deterministic, fake KSeF number and checksum and is locked like a submitted one.
  def get_or_create_sales_invoice(inv_number, org_id, attrs) do
    case find_sales_invoice(inv_number, org_id) do
      nil ->
        seed_sales_invoice!(
          org_id,
          Map.put(attrs, "invoice_number", inv_number),
          ksef_fields(inv_number, attrs)
        )

      invoice ->
        invoice
    end
  end

  # A draft has no number yet; `key` identifies it through its internal note.
  def get_or_create_sales_invoice_draft(key, org_id, attrs) do
    case find_sales_invoice_draft(key, org_id) do
      nil -> seed_sales_invoice!(org_id, attrs, %{invoice_number: nil, internal_note: key})
      invoice -> invoice
    end
  end

  defp ksef_fields(inv_number, attrs) do
    digest = :sha256 |> :crypto.hash(inv_number) |> Base.encode16()
    issue_date = Map.fetch!(attrs, "issue_date")
    seller_nip = Map.get(attrs, "seller_nip", bc_seller_info()["seller_nip"])

    number =
      "#{seller_nip}-#{Calendar.strftime(issue_date, "%Y%m%d")}-#{binary_part(digest, 0, 12)}"

    %{
      ksef_number: "#{number}-#{Firmowid.Ksef.InvoiceNumber.checksum(number)}",
      ksef_invoice_checksum: "seed-" <> String.downcase(binary_part(digest, 0, 32)),
      locked_at: DateTime.new!(issue_date, ~T[12:00:00], "Etc/UTC")
    }
  end

  defp seed_sales_invoice!(org_id, attrs, lifecycle_fields) do
    {items_raw, invoice_attrs} = Map.pop(attrs, "sales_invoice_items", [])

    invoice_data =
      bc_seller_info()
      |> Map.merge(invoice_attrs)
      |> atomize_string_keys()
      |> Map.merge(lifecycle_fields)
      |> Map.put(:organization_id, org_id)
      |> Map.put(:ksef_invoice_kind, :vat)

    currency_rate = seed_currency_rate(invoice_data)

    invoice =
      Ash.Seed.seed!(
        SalesInvoice,
        Map.merge(invoice_data, currency_rate_source(currency_rate, invoice_data)),
        tenant: org_id
      )

    Enum.with_index(items_raw, fn item_raw, index ->
      item_data =
        item_raw
        |> atomize_string_keys()
        |> Map.merge(%{
          sales_invoice_id: invoice.id,
          organization_id: org_id,
          index: index,
          currency_rate: currency_rate
        })
        |> ensure_decimal_fields([:quantity, :unit_price])

      Ash.Seed.seed!(SalesInvoiceItem, item_data, tenant: org_id)
    end)

    invoice
  end

  # Seeding skips `Changes.SetCurrencyRates` and does not call NBP, so a foreign-currency invoice
  # converts at a fixed rate in place of NBP's.
  @seed_currency_rates %{"EUR" => "4.2500", "GBP" => "4.9500", "USD" => "3.9500"}

  defp seed_currency_rate(invoice_data) do
    case Map.get(invoice_data, :currency, "PLN") do
      "PLN" -> nil
      currency -> Decimal.new(Map.fetch!(@seed_currency_rates, currency))
    end
  end

  defp currency_rate_source(nil, _invoice_data), do: %{}

  defp currency_rate_source(_currency_rate, invoice_data),
    do: %{currency_rate_source: :nbp, nbp_table: "001/A/NBP/SEED", nbp_table_date: Map.get(invoice_data, :issue_date)}

  defp atomize_string_keys(map) do
    Map.new(map, fn
      {key, value} when is_binary(key) -> {Map.get(@string_key_to_atom, key, key), value}
      {key, value} -> {key, value}
    end)
  end

  defp ensure_decimal_fields(map, fields) do
    Enum.reduce(fields, map, fn field, acc ->
      case Map.get(acc, field) do
        %Decimal{} -> acc
        value when is_number(value) -> Map.put(acc, field, Decimal.new("#{value}"))
        value when is_binary(value) -> Map.put(acc, field, Decimal.new(value))
        _ -> acc
      end
    end)
  end

  def get_or_create_cost_invoice(invoice_identifier, org_id, attrs) do
    case find_cost_invoice(invoice_identifier, org_id) do
      nil ->
        checksum =
          :sha256
          |> :crypto.hash("cost-invoice:#{invoice_identifier}:#{org_id}")
          |> Base.encode16(case: :lower)

        filename = "#{String.replace(invoice_identifier, "/", "-")}.pdf"

        blob =
          seed_blob!(
            %{
              blob_path: "seeds/cost-invoices/#{filename}",
              blob_checksum: checksum,
              original_filename: filename
            },
            org_id
          )

        Ash.Seed.seed!(
          CostInvoice,
          Map.merge(attrs, %{
            invoice_identifier: invoice_identifier,
            organization_id: org_id,
            blob_id: blob.id
          }),
          tenant: org_id
        )

      invoice ->
        invoice
    end
  end

  defp find_sales_invoice(inv_number, org_id) do
    query =
      SalesInvoice
      |> Ash.Query.filter(invoice_number == ^inv_number and organization_id == ^org_id)
      |> Ash.Query.limit(1)

    %{}
    |> SalesInvoice.list!(query: query, tenant: org_id, actor: @seed_actor, authorize?: false)
    |> List.first()
  end

  defp find_sales_invoice_draft(key, org_id) do
    query =
      SalesInvoice
      |> Ash.Query.filter(is_nil(invoice_number) and internal_note == ^key and organization_id == ^org_id)
      |> Ash.Query.limit(1)

    %{}
    |> SalesInvoice.list!(query: query, tenant: org_id, actor: @seed_actor, authorize?: false)
    |> List.first()
  end

  defp find_cost_invoice(invoice_identifier, org_id) do
    query =
      CostInvoice
      |> Ash.Query.filter(invoice_identifier == ^invoice_identifier and organization_id == ^org_id)
      |> Ash.Query.limit(1)

    %{}
    |> CostInvoice.list!(query: query, tenant: org_id, actor: @seed_actor, authorize?: false)
    |> List.first()
  end

  def seed_blob!(attrs, org_id, contents \\ @minimal_pdf) do
    blob =
      Ash.Seed.upsert!(Blob, Map.put(attrs, :organization_id, org_id),
        identity: :unique_checksum_per_org,
        tenant: org_id
      )

    upload_seed_blob_to_s3!(blob.blob_path, contents)

    blob
  end

  @doc "A one-page PDF with the given lines of ASCII text, for a file that is really read."
  def text_pdf(lines) do
    text = Enum.map_join(lines, " T* ", &"(#{&1}) Tj")
    stream = "BT /F1 12 Tf 16 TL 60 740 Td #{text} ET"

    objects = [
      "<</Type/Catalog/Pages 2 0 R>>",
      "<</Type/Pages/Kids[3 0 R]/Count 1>>",
      "<</Type/Page/MediaBox[0 0 612 792]/Parent 2 0 R/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>",
      "<</Length #{byte_size(stream)}>>stream\n#{stream}\nendstream",
      "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>"
    ]

    {body, offsets} =
      objects
      |> Enum.with_index(1)
      |> Enum.reduce({"%PDF-1.4\n", []}, fn {object, number}, {body, offsets} ->
        {body <> "#{number} 0 obj#{object}endobj\n", [byte_size(body) | offsets]}
      end)

    entries =
      offsets
      |> Enum.reverse()
      |> Enum.map_join(&"#{String.pad_leading("#{&1}", 10, "0")} 00000 n \r\n")

    body <>
      "xref\n0 6\n0000000000 65535 f \r\n#{entries}trailer<</Size 6/Root 1 0 R>>\nstartxref\n#{byte_size(body)}\n%%EOF\n"
  end

  def connect_sales_invoice_transaction!(sales_invoice_id, transaction_id, org_id) do
    if !sales_invoice_transaction_exists?(sales_invoice_id, transaction_id, org_id) do
      Ash.Seed.seed!(
        SalesInvoiceTransaction,
        %{
          sales_invoice_id: sales_invoice_id,
          transaction_id: transaction_id,
          organization_id: org_id
        },
        tenant: org_id
      )
    end

    :ok
  end

  def connect_cost_invoice_transaction!(cost_invoice_id, transaction_id, org_id) do
    if !cost_invoice_transaction_exists?(cost_invoice_id, transaction_id, org_id) do
      Ash.Seed.seed!(
        CostInvoiceTransaction,
        %{
          cost_invoice_id: cost_invoice_id,
          transaction_id: transaction_id,
          organization_id: org_id
        },
        tenant: org_id
      )
    end

    :ok
  end

  defp sales_invoice_transaction_exists?(sales_invoice_id, transaction_id, org_id) do
    query =
      SalesInvoiceTransaction
      |> Ash.Query.filter(
        sales_invoice_id == ^sales_invoice_id and
          transaction_id == ^transaction_id and
          organization_id == ^org_id
      )
      |> Ash.Query.limit(1)

    SalesInvoiceTransaction.read!(%{},
      query: query,
      tenant: org_id,
      actor: @seed_actor,
      authorize?: false
    ) != []
  end

  defp cost_invoice_transaction_exists?(cost_invoice_id, transaction_id, org_id) do
    query =
      CostInvoiceTransaction
      |> Ash.Query.filter(
        cost_invoice_id == ^cost_invoice_id and
          transaction_id == ^transaction_id and
          organization_id == ^org_id
      )
      |> Ash.Query.limit(1)

    CostInvoiceTransaction.read!(%{},
      query: query,
      tenant: org_id,
      actor: @seed_actor,
      authorize?: false
    ) != []
  end

  defp upload_seed_blob_to_s3!(blob_path, contents) do
    S3Client.upload_binary!(contents, blob_path, content_type: "application/pdf")
  end
end
