defmodule Firmowid.Ksef.KsefTestHelpers do
  @moduledoc """
  Helpers for KSeF FA(3) XSD validation in tests.

  Compiles the pinned official FA(3) schema with erlsom and provides
  validation and invoice fixture functions.

  All fixture functions use `Ash.Seed.seed!` to create real database records
  through the Ash resource layer, ensuring tests validate the full integration
  path from resource to XML rendering.

  All `build_*` functions require an `org_id:` keyword option specifying the
  organization UUID to use for the seeded records.
  """
  alias Firmowid.Core
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  # erlsom is a test-only dependency, suppress undefined module warning in non-test envs
  @compile {:no_warn_undefined, [:erlsom, :erlsom_lib]}

  @schema_dir Path.join(__DIR__, "fixtures/fa3")

  @doc "Generates a unique invoice number with an optional prefix."
  @spec unique_invoice_number(String.t()) :: String.t()
  def unique_invoice_number(prefix \\ "") do
    id = System.unique_integer([:positive])
    "#{prefix}#{id}/01/2026"
  end

  @doc "Builds an unsigned JWT-shaped token with a configurable expiration for KSeF tests."
  @spec jwt(pos_integer()) :: String.t()
  def jwt(seconds_from_now) do
    header = Base.url_encode64(Jason.encode!(%{"alg" => "none"}), padding: false)

    payload =
      Base.url_encode64(Jason.encode!(%{"exp" => System.os_time(:second) + seconds_from_now}),
        padding: false
      )

    "#{header}.#{payload}.signature"
  end

  @doc """
  Builds a self-signed company seal for a NIP, as `{certificate_pem, private_key_pem}`. Only the
  KSeF test environment accepts it in place of a qualified seal.
  """
  @spec company_seal(String.t()) :: {String.t(), String.t()}
  def company_seal(nip) do
    private_key = X509.PrivateKey.new_ec(:secp256r1)
    organization_identifier = "VATPL-" <> nip
    {:rdnSequence, names} = X509.RDNSequence.new("/C=PL/O=Acme Sp. z o.o./CN=Acme")

    # X509 names no organizationIdentifier (2.5.4.97), so it goes in as an encoded UTF8String.
    utf8_string = <<0x0C, byte_size(organization_identifier), organization_identifier::binary>>

    subject =
      {:rdnSequence, names ++ [[{:AttributeTypeAndValue, {2, 5, 4, 97}, {:asn1_OPENTYPE, utf8_string}}]]}

    certificate =
      X509.Certificate.self_signed(private_key, subject,
        template: :server,
        validity: 30,
        hash: :sha256
      )

    {X509.Certificate.to_pem(certificate), X509.PrivateKey.to_pem(private_key)}
  end

  @doc """
  Returns a random valid NIP that KSeF accepts: FA(3)'s `TNrNIP` has no leading zero and no two
  zeros after the first digit. A fresh NIP per run keeps external tests clear of KSeF's
  per-taxpayer limits.
  """
  @spec random_nip() :: String.t()
  def random_nip do
    nip = Enum.map_join(1..10, fn _ -> Enum.random(0..9) end)

    if Firmowid.Core.Nip.valid?(nip) and Regex.match?(~r/^[1-9](\d[1-9]|[1-9]\d)\d{7}$/, nip),
      do: nip,
      else: random_nip()
  end

  @doc "Encodes a certificate and its key as the `credentials` of a certificate `Credential`."
  @spec certificate_credentials(String.t(), String.t()) :: String.t()
  def certificate_credentials(certificate, private_key) do
    Jason.encode!(%{
      "certificate" => certificate,
      "private_key" => private_key,
      "private_key_password" => nil
    })
  end

  @doc """
  Connects the scope's organization to the KSeF test environment for the running test: gives it a
  random NIP, signs in with a self-signed company seal and stores a working certificate credential.
  Only the KSeF test environment accepts the seal.
  """
  @spec connect_to_ksef_test!(Scope.t()) :: Credential.t()
  def connect_to_ksef_test!(scope) do
    original_config = Application.fetch_env!(:firmowid, :ksef)
    Application.put_env(:firmowid, :ksef, Keyword.put(original_config, :request_options, []))
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:firmowid, :ksef, original_config) end)

    # KSeF refuses the leading zero of the fixture organization's NIP.
    nip = random_nip()

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{nip: nip})

    {seal, seal_key} = company_seal(nip)

    {:ok, %{access_token: access_token}} =
      ApiClient.auth_with_ksef_certificate(nip, seal, seal_key, nil)

    Cachex.put(:ksef, {:access_token, scope.tenant}, access_token)

    Ash.Seed.seed!(Credential, %{
      organization_id: scope.tenant,
      status: :working,
      auth_type: :certificate,
      credentials: certificate_credentials(seal, seal_key)
    })
  end

  @doc "Compiles the FA(3) XSD schema with erlsom. Returns the compiled model."
  @spec compile_ksef_schema!() :: term()
  def compile_ksef_schema! do
    schema_path = Path.join(@schema_dir, "schemat.xsd")
    charlist_path = String.to_charlist(schema_path)
    include_dir = String.to_charlist(@schema_dir)

    # Official schemas use HTTP locations. Resolve only their local filenames
    # through erlsom's include callback so validation never fetches the network.
    include_fun = fn namespace, location, includes, dirs ->
      :erlsom_lib.findFile(namespace, :filename.basename(location), includes, dirs)
    end

    case :erlsom.compile_xsd_file(charlist_path,
           include_dirs: [include_dir],
           include_fun: include_fun
         ) do
      {:ok, model} -> model
      {:error, reason} -> raise RuntimeError, "Failed to compile KSeF schema: #{inspect(reason)}"
    end
  end

  @doc "Validates XML against a compiled XSD model. Returns `:ok` or `{:error, reason}`."
  @spec validate_xml(binary(), term()) :: :ok | {:error, term()}
  def validate_xml(xml, model) when is_binary(xml) do
    case :erlsom.scan(xml, model) do
      {:ok, _record, _rest} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Builds a domestic VAT invoice fixture with configurable rate, items, and buyer.

  Requires `org_id:` in opts.
  """
  @spec build_domestic_invoice(keyword()) :: map()
  def build_domestic_invoice(opts \\ []) do
    org_id = Keyword.fetch!(opts, :org_id)
    vat_rate = Keyword.get(opts, :vat_rate, "23")
    item_count = Keyword.get(opts, :items, 1)

    invoice =
      seed_invoice!(%{
        invoice_number: unique_invoice_number(),
        issue_date: ~D[2026-01-15],
        sale_date: Keyword.get(opts, :sale_date, ~D[2026-01-15]),
        due_date: ~D[2026-01-30],
        currency: "PLN",
        payment_method: :transfer,
        seller_nip: "1234567890",
        seller_display_name: "Test Seller Sp. z o.o.",
        seller_address: "ul. Testowa 1, 00-001 Warszawa",
        seller_account_number: "12345678901234567890123456",
        buyer_type: :company,
        buyer_id: "9876543210",
        buyer_full_name: Keyword.get(opts, :buyer_name, "Test Buyer S.A."),
        buyer_address: Keyword.get(opts, :buyer_address, "ul. Kupiecka 2, 00-002 Krakow"),
        buyer_country: "PL",
        is_reverse_charge: false,
        ksef_invoice_kind: :vat,
        invoice_type: :poland,
        organization_id: org_id
      })

    seed_items!(invoice, build_item_attrs(item_count, vat_rate, opts))

    Ash.load!(
      invoice,
      [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(invoice.organization_id)
    )
  end

  @doc """
  Builds a multi-rate invoice fixture with items at 23%, 8%, and 5% VAT.

  Requires `org_id:` in opts.
  """
  @spec build_multi_rate_invoice(keyword()) :: map()
  def build_multi_rate_invoice(opts \\ []) do
    org_id = Keyword.fetch!(opts, :org_id)

    invoice =
      seed_invoice!(%{
        invoice_number: unique_invoice_number(),
        issue_date: ~D[2026-01-15],
        sale_date: ~D[2026-01-15],
        due_date: ~D[2026-01-30],
        currency: "PLN",
        payment_method: :transfer,
        seller_nip: "1234567890",
        seller_display_name: "Test Seller Sp. z o.o.",
        seller_address: "ul. Testowa 1, 00-001 Warszawa",
        seller_account_number: "12345678901234567890123456",
        buyer_type: :company,
        buyer_id: "9876543210",
        buyer_full_name: Keyword.get(opts, :buyer_name, "Test Buyer S.A."),
        buyer_address: "ul. Kupiecka 2, 00-002 Krakow",
        buyer_country: "PL",
        is_reverse_charge: false,
        ksef_invoice_kind: :vat,
        invoice_type: :poland,
        organization_id: org_id
      })

    items = [
      %{
        name: "Service at 23%",
        quantity: Decimal.new("1"),
        unit: "szt.",
        unit_price: Decimal.new("100.00"),
        vat_rate: "23"
      },
      %{
        name: "Service at 8%",
        quantity: Decimal.new("1"),
        unit: "szt.",
        unit_price: Decimal.new("100.00"),
        vat_rate: "8"
      },
      %{
        name: "Service at 5%",
        quantity: Decimal.new("1"),
        unit: "szt.",
        unit_price: Decimal.new("100.00"),
        vat_rate: "5"
      }
    ]

    seed_items!(invoice, items)

    Ash.load!(
      invoice,
      [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(invoice.organization_id)
    )
  end

  @doc """
  Builds a reverse charge (oo) invoice fixture for EU B2B.

  Requires `org_id:` in opts.
  """
  @spec build_reverse_charge_invoice(keyword()) :: map()
  def build_reverse_charge_invoice(opts \\ []) do
    org_id = Keyword.fetch!(opts, :org_id)

    invoice =
      seed_invoice!(%{
        invoice_type: :foreign,
        invoice_number: unique_invoice_number(),
        issue_date: ~D[2026-01-15],
        sale_date: ~D[2026-01-15],
        due_date: ~D[2026-01-30],
        currency: Keyword.get(opts, :currency, "EUR"),
        payment_method: :transfer,
        seller_nip: "1234567890",
        seller_display_name: "Test Seller Sp. z o.o.",
        seller_address: "ul. Testowa 1, 00-001 Warszawa",
        seller_account_number: "12345678901234567890123456",
        buyer_type: :company,
        buyer_id: "123456789",
        buyer_full_name: "German Client GmbH",
        buyer_address: "Teststrasse 1, 10115 Berlin",
        buyer_country: "DE",
        is_reverse_charge: true,
        ksef_invoice_kind: :vat,
        organization_id: org_id
      })

    seed_items!(invoice, [
      %{
        name: "Software Development Services",
        quantity: Decimal.new("40"),
        unit: "h",
        unit_price: Decimal.new("100.00"),
        vat_rate: "oo"
      }
    ])

    Ash.load!(
      invoice,
      [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(invoice.organization_id)
    )
  end

  @doc """
  Builds an EU VAT invoice fixture with French buyer and standard 23% rate.

  Requires `org_id:` in opts.
  """
  @spec build_eu_vat_invoice(keyword()) :: map()
  def build_eu_vat_invoice(opts \\ []) do
    org_id = Keyword.fetch!(opts, :org_id)

    invoice =
      seed_invoice!(%{
        invoice_number: unique_invoice_number(),
        issue_date: ~D[2026-01-15],
        sale_date: ~D[2026-01-15],
        due_date: ~D[2026-01-30],
        currency: "PLN",
        payment_method: :transfer,
        seller_nip: "1234567890",
        seller_display_name: "Test Seller Sp. z o.o.",
        seller_address: "ul. Testowa 1, 00-001 Warszawa",
        seller_account_number: "12345678901234567890123456",
        buyer_type: :company,
        buyer_id: "12345678901",
        buyer_full_name: Keyword.get(opts, :buyer_name, "French Company SARL"),
        buyer_address: "1 Rue de Test, 75001 Paris",
        buyer_country: "FR",
        is_reverse_charge: false,
        ksef_invoice_kind: :vat,
        invoice_type: :poland,
        organization_id: org_id
      })

    seed_items!(invoice, [
      %{
        name: "Consulting Services",
        quantity: Decimal.new("10"),
        unit: "h",
        unit_price: Decimal.new("150.00"),
        vat_rate: "23"
      }
    ])

    Ash.load!(
      invoice,
      [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(invoice.organization_id)
    )
  end

  @doc """
  Builds an invoice fixture with a non-EU buyer (US) using NrID identification.

  Uses `oo` (reverse charge) VAT rate to test the renderer's handling of the
  combination, even though the correct business rate for US buyers is `np I`.

  Requires `org_id:` in opts.
  """
  @spec build_other_id_invoice(keyword()) :: map()
  def build_other_id_invoice(opts \\ []) do
    org_id = Keyword.fetch!(opts, :org_id)

    invoice =
      seed_invoice!(%{
        invoice_type: :foreign,
        invoice_number: unique_invoice_number(),
        issue_date: ~D[2026-01-15],
        sale_date: ~D[2026-01-15],
        due_date: ~D[2026-01-30],
        currency: "USD",
        payment_method: :transfer,
        seller_nip: "1234567890",
        seller_display_name: "Test Seller Sp. z o.o.",
        seller_address: "ul. Testowa 1, 00-001 Warszawa",
        seller_account_number: "12345678901234567890123456",
        buyer_type: :company,
        buyer_id: "US123456789",
        buyer_full_name: Keyword.get(opts, :buyer_name, "US Corporation Inc."),
        buyer_address: "123 Main St, New York, NY 10001",
        buyer_country: "US",
        is_reverse_charge: true,
        ksef_invoice_kind: :vat,
        organization_id: org_id
      })

    seed_items!(invoice, [
      %{
        name: "Software License",
        quantity: Decimal.new("1"),
        unit: "szt.",
        unit_price: Decimal.new("5000.00"),
        vat_rate: "oo"
      }
    ])

    Ash.load!(
      invoice,
      [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(invoice.organization_id)
    )
  end

  @doc """
  Builds an invoice fixture with an individual buyer (no tax ID, BrakID=1).

  Requires `org_id:` in opts.
  """
  @spec build_no_id_invoice(keyword()) :: map()
  def build_no_id_invoice(opts \\ []) do
    org_id = Keyword.fetch!(opts, :org_id)

    invoice =
      seed_invoice!(%{
        invoice_number: unique_invoice_number(),
        issue_date: ~D[2026-01-15],
        sale_date: ~D[2026-01-15],
        due_date: ~D[2026-01-30],
        currency: "PLN",
        payment_method: :transfer,
        seller_nip: "1234567890",
        seller_display_name: "Test Seller Sp. z o.o.",
        seller_address: "ul. Testowa 1, 00-001 Warszawa",
        seller_account_number: "12345678901234567890123456",
        buyer_type: :individual,
        buyer_id: nil,
        buyer_given_name: Keyword.get(opts, :buyer_first_name, "Jan"),
        buyer_surname: Keyword.get(opts, :buyer_last_name, "Kowalski"),
        buyer_address: Keyword.get(opts, :buyer_address, "ul. Prywatna 5, 00-005 Warszawa"),
        buyer_country: "PL",
        is_reverse_charge: false,
        ksef_invoice_kind: :vat,
        invoice_type: :poland,
        organization_id: org_id
      })

    seed_items!(invoice, [
      %{
        name: "Retail Service",
        quantity: Decimal.new("1"),
        unit: "szt.",
        unit_price: Decimal.new("200.00"),
        vat_rate: "23"
      }
    ])

    Ash.load!(
      invoice,
      [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(invoice.organization_id)
    )
  end

  @doc "Simulates KSeF submission by locking the invoice and optionally assigning a KSeF number."
  @spec simulate_ksef_submission(map(), keyword()) :: map()
  def simulate_ksef_submission(invoice, opts \\ []) do
    ksef_number =
      if Keyword.get(opts, :with_ksef_number, false) do
        # KSeF number format: NIP-DATE-HEXHEX-HEXHEX-HEX
        hex = 8 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :upper)

        "1234567890-20260115-#{String.slice(hex, 0, 6)}-#{String.slice(hex, 6, 6)}-#{String.slice(hex, 12, 2)}"
      end

    Ash.Seed.update!(invoice, %{locked_at: DateTime.utc_now(), ksef_number: ksef_number})
  end

  @doc "Builds a correction (KOR) invoice fixture referencing the given original invoice."
  @spec build_correction_invoice(map(), keyword()) :: map()
  def build_correction_invoice(original, opts \\ []) do
    correction =
      seed_invoice!(%{
        invoice_number: unique_invoice_number("KOR/"),
        issue_date: ~D[2026-01-20],
        sale_date: ~D[2026-01-15],
        due_date: ~D[2026-02-05],
        payment_method: original.payment_method,
        ksef_invoice_kind: :kor,
        corrected_invoice_id: original.id,
        # Copy fields from original
        invoice_type: original.invoice_type,
        currency: original.currency,
        # A correction converts at the rate of the invoice it corrects.
        currency_rate_source: original.currency_rate_source,
        nbp_table: original.nbp_table,
        nbp_table_date: original.nbp_table_date,
        seller_nip: original.seller_nip,
        seller_display_name: original.seller_display_name,
        seller_address: original.seller_address,
        seller_name: original.seller_name,
        seller_surname: original.seller_surname,
        seller_account_number: original.seller_account_number,
        buyer_type: original.buyer_type,
        buyer_id: original.buyer_id,
        buyer_full_name: original.buyer_full_name,
        buyer_given_name: original.buyer_given_name,
        buyer_surname: original.buyer_surname,
        buyer_display_name: original.buyer_display_name,
        buyer_address: original.buyer_address,
        buyer_country: original.buyer_country,
        buyer_address_country: original.buyer_address_country,
        buyer_other_tax_id: original.buyer_other_tax_id,
        buyer_is_different_mail_address: original.buyer_is_different_mail_address,
        buyer_mail_address: original.buyer_mail_address,
        buyer_mail_country: original.buyer_mail_country,
        buyer_email: original.buyer_email,
        buyer_phone: original.buyer_phone,
        buyer_description: original.buyer_description,
        buyer_pesel: original.buyer_pesel,
        is_reverse_charge: original.is_reverse_charge,
        is_cash_account: original.is_cash_account,
        counterparty_id: original.counterparty_id,
        organization_id: original.organization_id
      })

    items =
      Keyword.get(opts, :items, [
        %{
          name: "Corrected Service",
          quantity: Decimal.new("-1"),
          unit: "szt.",
          unit_price: Decimal.new("100.00"),
          vat_rate: "23"
        }
      ])

    seed_items!(correction, items)

    Ash.load!(
      correction,
      [:corrected_invoice, sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(correction.organization_id)
    )
  end

  defp load_opts(organization_id) do
    actor = %SystemActor{org_id: organization_id, role: :sales_invoice_processor}
    [scope: %Scope{actor: actor, tenant: organization_id}]
  end

  # Seeds invoice line items from a list of attribute maps.
  @doc """
  Moves a seeded invoice to `currency`, converting at the NBP test stub's rate of 4.00 as if it
  had been issued in it.
  """
  @spec in_currency(SalesInvoice.t(), String.t()) :: SalesInvoice.t()
  def in_currency(invoice, currency) do
    invoice =
      Ash.Seed.update!(
        invoice,
        Map.put(stub_rate_source(invoice.issue_date), :currency, currency)
      )

    items =
      Enum.map(
        invoice.sales_invoice_items,
        &Ash.Seed.update!(&1, %{currency_rate: Decimal.new("4.0")})
      )

    Ash.load!(
      %{invoice | sales_invoice_items: items},
      [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      load_opts(invoice.organization_id)
    )
  end

  defp stub_rate_source(issue_date),
    do: %{currency_rate_source: :nbp, nbp_table: "001/A/NBP/TEST", nbp_table_date: issue_date}

  # An issued foreign-currency invoice converts at the NBP test stub's rate.
  defp seed_invoice!(%{currency: "PLN"} = attrs), do: Ash.Seed.seed!(SalesInvoice, attrs)

  defp seed_invoice!(attrs), do: Ash.Seed.seed!(SalesInvoice, Map.merge(stub_rate_source(attrs.issue_date), attrs))

  # A foreign-currency invoice's lines convert at the NBP test stub's rate, as if issued.
  defp seed_items!(invoice, item_attrs) do
    currency_rate = if invoice.currency != "PLN", do: Decimal.new("4.0")

    item_attrs
    |> Enum.with_index()
    |> Enum.each(fn {attrs, index} ->
      Ash.Seed.seed!(
        SalesInvoiceItem,
        Map.merge(attrs, %{
          sales_invoice_id: invoice.id,
          organization_id: invoice.organization_id,
          index: index,
          currency_rate: currency_rate
        })
      )
    end)
  end

  defp build_item_attrs(count, vat_rate, opts) do
    item_name = Keyword.get(opts, :item_name, "Usluga programistyczna")
    quantity = Keyword.get(opts, :quantity, Decimal.new("1"))

    for i <- 1..count do
      %{
        name: if(count > 1, do: "#{item_name} #{i}", else: item_name),
        quantity: quantity,
        unit: "szt.",
        unit_price: Decimal.new("100.00"),
        vat_rate: vat_rate
      }
    end
  end
end
