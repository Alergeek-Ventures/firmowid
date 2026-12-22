defmodule Firmowid.Invoicing.SalesInvoiceThirdPartyTest do
  @moduledoc false
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Ksef.KsefTestHelpers

  alias Ash.Error.Invalid
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.Services.SalesInvoiceImport
  alias Firmowid.Ksef.Services.SalesInvoiceParser
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  @moduletag :ksef_xsd

  # Made-up identifiers with valid NIP checksums.
  @municipality_nip "1234563218"
  @school_nip "7654321011"
  @co_buyer_nip "9876543210"
  @factor_nip "5555555555"

  @stated_fields [
    :role,
    :role_description,
    :share,
    :type,
    :tax_id,
    :internal_id,
    :country,
    :full_name,
    :address,
    :email,
    :account_number,
    :bank_name
  ]

  setup_all do
    %{model: compile_ksef_schema!()}
  end

  setup do
    user = admin_fixture()

    user.member.organization_id
    |> Firmowid.Core.get_organization!(actor: user, tenant: user.member.organization_id)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    InvoicingFixtures.connect_ksef!(user.member.organization_id)
    %{scope: %Scope{actor: user, tenant: user.member.organization_id}}
  end

  test "a municipality's invoice names its school, a branch and an additional buyer, and a factor is read back from KSeF",
       %{scope: scope, model: model} do
    invoice = issue!(scope, municipality_parties())

    assert [
             %{role: :local_government_unit, send_email: true},
             %{role: :recipient, internal_id: "1234563218-00001"},
             %{role: :co_buyer}
           ] = invoice.third_parties

    # Firmowid issues no invoice naming a factor; one comes only with an imported document.
    Ash.Seed.seed!(SalesInvoiceThirdParty, %{
      organization_id: scope.tenant,
      sales_invoice_id: invoice.id,
      index: 3,
      role: :factor,
      tax_id: @factor_nip,
      full_name: "Faktor Przykładowy Sp. z o.o.",
      address: "ul. Finansowa 2, 00-002 Warszawa",
      country: "PL",
      account_number: "61 1090 1014 0000 0712 1981 2874",
      bank_name: "Bank Przykładowy S.A."
    })

    invoice = Ash.load!(invoice, [:third_parties], scope: scope, reuse_values?: false)

    xml = invoice |> InvoiceRenderer.render_fa3(scope: scope) |> IO.iodata_to_binary()

    assert :ok = validate_xml(xml, model)
    assert xml =~ "<JST>1</JST>"
    assert xml =~ "<GV>2</GV>"
    assert xml =~ ~r"<NIP>#{@school_nip}</NIP>\s*<Nazwa>Szkoła Podstawowa nr 5</Nazwa>"
    assert xml =~ ~r"<IDWew>1234563218-00001</IDWew>"
    assert xml =~ ~r"<Rola>4</Rola>\s*<Udzial>25</Udzial>"
    assert xml =~ ~r"<RachunekBankowyFaktora>\s*<NrRB>61109010140000071219812874</NrRB>"

    # The same document from KSeF, as another organization imports it.
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)
    assert stated(attrs.third_parties) == stated(invoice.third_parties)

    importer = admin_fixture()
    importer_scope = %Scope{actor: importer, tenant: importer.member.organization_id}
    ksef_number = "#{@factor_nip}-20260110-ABCDEF123456-AB"

    assert %{created: 1} =
             SalesInvoiceImport.import_package(
               %{ksef_number => %{"permanentStorageDate" => "2026-01-10T10:00:00Z"}},
               [{"#{ksef_number}.xml", xml}],
               importer_scope
             )

    [imported] = Invoicing.list_sales_invoices!(load: [:third_parties], scope: importer_scope)
    assert stated(imported.third_parties) == stated(invoice.third_parties)
    assert Enum.all?(imported.third_parties, &(&1.send_email == false))
  end

  test "a correction keeps the third parties and their additional buyers", %{scope: scope} do
    invoice = issue!(scope, municipality_parties())
    Ash.Seed.update!(invoice, %{ksef_number: "#{@municipality_nip}-20260110-ABCDEF123456-AB"})
    [school, _branch, co_buyer] = municipality_parties()

    assert {:ok, copied} = preview_correction(scope, invoice, nil)
    assert stated(copied.third_parties) == stated(invoice.third_parties)

    assert {:error, %Invalid{errors: errors}} =
             preview_correction(scope, invoice, [school, %{co_buyer | share: Decimal.new(30)}])

    assert Enum.any?(errors, &match?(%{field: :third_parties}, &1))

    # Without the additional buyer the correction still states it; the branch is removed.
    assert {:ok, corrected} =
             Oban.Testing.with_testing_mode(:manual, fn ->
               Invoicing.correct_sales_invoice(
                 %{original_invoice_id: invoice.id, input: correction_input([school])},
                 scope: scope,
                 load: [:third_parties]
               )
             end)

    assert [:local_government_unit, :co_buyer] == Enum.map(corrected.third_parties, & &1.role)
  end

  test "a new invoice names no factor, and a local government unit or VAT group member needs its NIP or internal ID",
       %{scope: scope} do
    factor = %{role: :factor, full_name: "Faktor Przykładowy Sp. z o.o.", country: "PL"}

    assert {:error, %Invalid{errors: [%{field: :role, path: [:third_parties, 0]}]}} =
             Invoicing.draft_sales_invoice(%{input: input([factor])}, scope: scope)

    unit = %{role: :vat_group_member, full_name: "Spółka Grupy Przykładowej", country: "PL"}

    assert {:error, %Invalid{errors: errors}} =
             Invoicing.draft_sales_invoice(%{input: input([unit])}, scope: scope)

    assert Enum.any?(errors, &match?(%{field: :tax_id, path: [:third_parties, 0]}, &1))

    assert {:ok, _draft} =
             Invoicing.draft_sales_invoice(
               %{input: input([Map.put(unit, :internal_id, "#{@municipality_nip}-00002")])},
               scope: scope
             )
  end

  test "a school saved without a NIP is named on the municipality's invoice, but not as a local government unit",
       %{scope: scope, model: model} do
    municipality =
      Invoicing.create_counterparty!(
        %{full_name: "Gmina Przykładowo", tax_id: @municipality_nip, country: "PL"},
        scope: scope
      )

    school = %{
      full_name: "Szkoła Podstawowa nr 5",
      address: "ul. Szkolna 5, 00-005 Przykładowo",
      country: "PL"
    }

    assert {:error, %Invalid{errors: [%{field: :tax_id}]}} =
             Invoicing.create_counterparty(school, scope: scope)

    school =
      school
      |> Map.put(:unit_of_id, municipality.id)
      |> Invoicing.create_counterparty!(scope: scope)

    party =
      &(school
        |> ThirdPartyInput.from_counterparty(%{role: &1})
        |> Map.take(ThirdPartyInput.fields()))

    invoice = issue!(scope, [party.(:recipient)])

    assert [%{counterparty_id: id, tax_id: nil, internal_id: nil}] = invoice.third_parties
    assert id == school.id

    xml = invoice |> InvoiceRenderer.render_fa3(scope: scope) |> IO.iodata_to_binary()

    assert :ok = validate_xml(xml, model)
    assert xml =~ ~r"<BrakID>1</BrakID>\s*<Nazwa>Szkoła Podstawowa nr 5</Nazwa>"
    assert xml =~ "<Rola>2</Rola>"

    assert {:error, %Invalid{errors: [%{field: :tax_id, path: [:third_parties, 0]}]}} =
             Invoicing.draft_sales_invoice(%{input: input([party.(:local_government_unit)])},
               scope: scope
             )
  end

  test "a unit without an identifier is read back from KSeF as a company with its whole name, an employee as a person",
       %{scope: scope} do
    unit = %{
      role: :recipient,
      full_name: "Szkoła Podstawowa nr 5",
      country: "PL",
      address: "ul. Szkolna 5"
    }

    described = Map.put(%{unit | role: :other}, :role_description, "Odbiorca")

    employee = %{
      role: :employee,
      type: :individual,
      given_name: "Jan Adam",
      surname: "Kowalski",
      country: "PL",
      address: "ul. Pracownicza 1"
    }

    xml =
      scope
      |> issue!([unit, described, employee])
      |> InvoiceRenderer.render_fa3(scope: scope)
      |> IO.iodata_to_binary()

    assert {:ok, %{third_parties: parties}} = SalesInvoiceParser.parse(xml)

    assert [
             %{role: :recipient, type: :company, full_name: "Szkoła Podstawowa nr 5"},
             %{role: :other, type: :company, full_name: "Szkoła Podstawowa nr 5"},
             %{role: :employee, type: :individual, given_name: "Jan Adam", surname: "Kowalski"}
           ] = parties
  end

  test "another organization's counterparty is not a buyer's party", %{scope: scope} do
    other = admin_fixture()

    foreign =
      Invoicing.create_counterparty!(
        %{
          tax_id: @factor_nip,
          full_name: "Faktor Obcy Sp. z o.o.",
          country: "PL",
          address: "ul. Obca 1"
        },
        scope: %Scope{actor: other, tenant: other.member.organization_id}
      )

    buyer =
      Invoicing.create_counterparty!(
        %{
          tax_id: @municipality_nip,
          full_name: "Gmina Przykładowo",
          country: "PL",
          address: "ul. Rynek 1"
        },
        scope: scope
      )

    assert {:error, %Invalid{errors: [%{field: :party_id}]}} =
             Invoicing.create_counterparty_third_party(
               %{buyer_id: buyer.id, party_id: foreign.id, role: :recipient},
               scope: scope
             )
  end

  defp municipality_parties do
    [
      %{
        role: :local_government_unit,
        tax_id: @school_nip,
        full_name: "Szkoła Podstawowa nr 5",
        address: "ul. Szkolna 5, 00-005 Przykładowo",
        country: "PL",
        email: "sekretariat@szkola.example.com"
      },
      %{
        role: :recipient,
        internal_id: "#{@municipality_nip}-00001",
        full_name: "Oddział Północ",
        country: "PL"
      },
      %{
        role: :co_buyer,
        tax_id: @co_buyer_nip,
        full_name: "Związek Gmin Przykładowych",
        address: "ul. Główna 3, 00-003 Przykładowo",
        country: "PL",
        share: Decimal.new(25)
      }
    ]
  end

  defp input(third_parties) do
    %{
      invoice_number: "FV/#{System.unique_integer([:positive])}/2026",
      sale_date: LocalDate.today(),
      due_date: Date.add(LocalDate.today(), 14),
      payment_method: :transfer,
      currency: "PLN",
      seller_account_number: "11 1111 1111 1111 1111 1111 1111",
      buyer_type: :company,
      buyer_id: @municipality_nip,
      buyer_full_name: "Gmina Przykładowo",
      buyer_address: "ul. Rynek 1, 00-001 Przykładowo",
      buyer_country: "PL",
      sales_invoice_items: [
        %{
          index: 0,
          name: "Pomoce dydaktyczne",
          quantity: 2,
          unit: "szt.",
          unit_price: Decimal.new("150.00"),
          vat_rate: "23"
        }
      ],
      third_parties: third_parties
    }
  end

  defp issue!(scope, third_parties) do
    Oban.Testing.with_testing_mode(:manual, fn ->
      %{input: input(third_parties)}
      |> Invoicing.issue_sales_invoice!(scope: scope)
      |> Ash.load!([:third_parties], scope: scope)
    end)
  end

  defp preview_correction(scope, invoice, third_parties) do
    Invoicing.preview_sales_invoice_correction(
      %{original_invoice_id: invoice.id, invoice: correction_input(third_parties)},
      scope: scope
    )
  end

  defp correction_input(third_parties),
    do: %{input(third_parties) | invoice_number: "FK/#{System.unique_integer([:positive])}/2026"}

  defp stated(parties) do
    Enum.map(parties, fn party ->
      @stated_fields
      |> Map.new(&{&1, Map.get(party, &1)})
      |> Map.update!(:share, &(&1 && Decimal.normalize(&1)))
      |> Map.update!(:account_number, &(&1 && String.replace(&1, " ", "")))
    end)
  end
end
