defmodule Firmowid.Ksef.Workers.AdvanceCorrectionTest do
  @moduledoc false

  # An advance invoice imported from KSeF expects its payment; a correction of the advance (KOR_ZAL)
  # moves that expectation to the amount the corrections leave.
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Ksef.Services.SalesInvoiceImport
  alias Firmowid.Scope

  setup do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    assert %{created: 1} = import_documents(scope, [advance()])
    assert [expected] = expected_payments(scope)
    assert Money.equal?(expected.amount, Money.new(:PLN, "123.00"))

    %{admin: admin, scope: scope, expected: expected}
  end

  test "an expected payment follows the corrections of its advance", %{
    scope: scope,
    expected: expected
  } do
    lowered = correction("1", from: "100.00", to: "80.00", stored_at: "2026-03-08T09:00:00Z")
    lowered_again = correction("2", from: "80.00", to: "60.00", stored_at: "2026-03-10T09:00:00Z")

    assert %{created: 1} = import_documents(scope, [lowered])
    assert_expected(scope, expected, "98.40")

    assert %{created: 1} = import_documents(scope, [lowered_again])
    assert_expected(scope, expected, "73.80")

    # The same correction again, as each fetch brings the last one.
    assert %{created: 0, skipped_known: 1} = import_documents(scope, [lowered_again])
    assert_expected(scope, expected, "73.80")
  end

  test "an advance corrected to zero expects no payment until a later correction raises it", %{
    scope: scope,
    expected: expected
  } do
    to_zero = correction("1", from: "100.00", to: "0.00", stored_at: "2026-03-08T09:00:00Z")
    assert %{created: 1} = import_documents(scope, [to_zero])
    assert expected_payments(scope) == []

    raised = correction("2", from: "0.00", to: "50.00", stored_at: "2026-03-09T09:00:00Z")
    assert %{created: 1} = import_documents(scope, [raised])
    assert [%{date: date, amount: amount}] = expected_payments(scope)
    assert {date, amount} == {expected.date, Money.new(:PLN, "61.50")}
  end

  test "a payment the bank already brought stays as it is", %{
    admin: admin,
    scope: scope,
    expected: expected
  } do
    transaction =
      Ash.Seed.seed!(Transaction, %{
        organization_id: scope.tenant,
        bank_account_id: bank_account_fixture!(admin).id,
        amount: Money.new(:PLN, "123.00"),
        booking_date: expected.date,
        value_date: expected.date
      })

    Finances.connect_expected_transaction_transactions!(expected, [transaction.id], scope: scope)

    for document <- [
          correction("1", from: "100.00", to: "80.00", stored_at: "2026-03-08T09:00:00Z"),
          correction("2", from: "80.00", to: "0.00", stored_at: "2026-03-09T09:00:00Z")
        ] do
      assert %{created: 1} = import_documents(scope, [document])
      assert_expected(scope, expected, "123.00")
    end
  end

  test "an amount a person gave stays, and undoing the edit returns the corrected one", %{
    scope: scope,
    expected: expected
  } do
    Finances.update_manual_expected_transaction!(expected, %{amount: Money.new(:PLN, "120.00")}, scope: scope)

    lowered = correction("1", from: "100.00", to: "80.00", stored_at: "2026-03-08T09:00:00Z")
    assert %{created: 1} = import_documents(scope, [lowered])
    edited = assert_expected(scope, expected, "120.00")

    Finances.restore_automatic_expected_transaction!(edited, scope: scope)
    assert_expected(scope, expected, "98.40")
  end

  defp assert_expected(scope, before, amount) do
    assert [expected] = expected_payments(scope)
    assert {expected.id, expected.date} == {before.id, before.date}
    assert Money.equal?(expected.amount, Money.new(:PLN, amount))
    expected
  end

  defp expected_payments(scope), do: Finances.list_expected_transactions!(%{}, scope: scope)

  defp import_documents(scope, documents) do
    metadata = Map.new(documents, &{&1.ksef_number, %{"permanentStorageDate" => &1.stored_at}})
    files = Enum.map(documents, &{"#{&1.ksef_number}.xml", &1.xml})

    SalesInvoiceImport.import_package(metadata, files, scope)
  end

  defp advance do
    %{
      ksef_number: "KSEF-ZAL",
      stored_at: "2026-03-07T09:00:00Z",
      xml: document_xml("ZAL/1", "ZAL", "", [{"100.00", false}])
    }
  end

  # `from` and `to` are the net amounts of the advance before and after the correction.
  defp correction(number, from: from, to: to, stored_at: stored_at) do
    corrected_xml = """
    <DaneFaKorygowanej><DataWystFaKorygowanej>2026-03-06</DataWystFaKorygowanej>
    <NrFaKorygowanej>ZAL/1</NrFaKorygowanej><NrKSeF>1</NrKSeF>
    <NrKSeFFaKorygowanej>KSEF-ZAL</NrKSeFFaKorygowanej></DaneFaKorygowanej>
    <P_15ZK>#{gross(from)}</P_15ZK>
    """

    %{
      ksef_number: "KSEF-KOR-ZAL-#{number}",
      stored_at: stored_at,
      xml: document_xml("KOR-ZAL/#{number}", "KOR_ZAL", corrected_xml, [{from, true}, {to, false}])
    }
  end

  defp document_xml(number, kind, corrected_xml, lines) do
    net = for {net, before?} <- lines, reduce: Decimal.new(0), do: (sum -> add(sum, net, before?))

    """
    <?xml version="1.0" encoding="utf-8"?>
    <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
      <Podmiot1>
        <DaneIdentyfikacyjne><NIP>7191575524</NIP><Nazwa>Acme Sp. z o.o.</Nazwa></DaneIdentyfikacyjne>
        <Adres><KodKraju>PL</KodKraju><AdresL1>ul. Mockowana 10, 00-100 Warszawa</AdresL1></Adres>
      </Podmiot1>
      <Podmiot2>
        <DaneIdentyfikacyjne><NIP>5260250274</NIP><Nazwa>Kupiec Sp. z o.o.</Nazwa></DaneIdentyfikacyjne>
        <Adres><KodKraju>PL</KodKraju><AdresL1>ul. Kupiecka 2, 00-002 Kraków</AdresL1></Adres>
      </Podmiot2>
      <Fa>
        <KodWaluty>PLN</KodWaluty>
        <P_1>2026-03-06</P_1>
        <P_2>#{number}</P_2>
        <P_13_1>#{net}</P_13_1>
        <P_14_1>#{Decimal.sub(gross(net), net)}</P_14_1>
        <P_15>#{gross(net)}</P_15>
        <RodzajFaktury>#{kind}</RodzajFaktury>
        #{corrected_xml}
        #{lines |> Enum.with_index(1) |> Enum.map_join(&line_xml/1)}
        <Platnosc><FormaPlatnosci>6</FormaPlatnosci></Platnosc>
      </Fa>
    </Faktura>
    """
  end

  defp line_xml({{net, before?}, index}) do
    """
    <FaWiersz><NrWierszaFa>#{index}</NrWierszaFa><P_7>Zaliczka</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>
    <P_9A>#{net}</P_9A><P_11>#{net}</P_11><P_12>23</P_12>#{if before?, do: "<StanPrzed>1</StanPrzed>"}</FaWiersz>
    """
  end

  defp add(sum, net, true), do: Decimal.sub(sum, net)
  defp add(sum, net, false), do: Decimal.add(sum, net)

  defp gross(net), do: net |> Decimal.new() |> Decimal.mult("1.23") |> Decimal.round(2)
end
