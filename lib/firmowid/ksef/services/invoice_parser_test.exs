defmodule Firmowid.Ksef.Services.InvoiceParserTest do
  @moduledoc """
  Tests for FA(3) XML invoice parser.

  Validates parsing of namespaced XML, various payment methods, optional
  fields, sale_date fallback to issue_date, and correction invoice metadata.
  """

  use ExUnit.Case, async: true

  alias Firmowid.Ksef.Services.InvoiceParser

  describe "parse/1" do
    test "handles missing optional FormaPlatnosci" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test Seller</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Test Address</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2025-01-01</P_1>
          <P_2>TEST/001</P_2>
          <P_15>100.00</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
          <Platnosc>
            <TerminPlatnosci>
              <Termin>2025-01-15</Termin>
            </TerminPlatnosci>
          </Platnosc>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      # Payment method should be absent (not in map since not in XML)
      assert is_nil(attrs.payment_method)

      # But due_date should be present
      assert attrs.due_date == ~D[2025-01-15]

      # Core fields present
      assert attrs.seller_nip == "1234567890"
      assert attrs.seller == "Test Seller"
      assert attrs.invoice_identifier == "TEST/001"
      assert Decimal.equal?(Money.to_decimal(attrs.amount), Decimal.new("100.00"))
    end

    test "parses namespaced input with tns prefix" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <tns:Faktura xmlns:tns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <tns:Podmiot1>
          <tns:DaneIdentyfikacyjne>
            <tns:NIP>7191575524</tns:NIP>
            <tns:Nazwa>Namespaced Seller</tns:Nazwa>
          </tns:DaneIdentyfikacyjne>
          <tns:Adres>
            <tns:KodKraju>PL</tns:KodKraju>
            <tns:AdresL1>Namespaced Address</tns:AdresL1>
          </tns:Adres>
        </tns:Podmiot1>
        <tns:Fa>
          <tns:KodWaluty>PLN</tns:KodWaluty>
          <tns:P_1>2026-03-06</tns:P_1>
          <tns:P_2>NS/2026/001</tns:P_2>
          <tns:P_15>123.45</tns:P_15>
          <tns:RodzajFaktury>VAT</tns:RodzajFaktury>
          <tns:Adnotacje>
            <tns:P_18A>1</tns:P_18A>
          </tns:Adnotacje>
          <tns:Platnosc>
            <tns:FormaPlatnosci>6</tns:FormaPlatnosci>
          </tns:Platnosc>
          <tns:FaWiersz>
            <tns:NrWierszaFa>1</tns:NrWierszaFa>
            <tns:P_7>Service A</tns:P_7>
            <tns:P_8B>2</tns:P_8B>
            <tns:P_9A>10.00</tns:P_9A>
          </tns:FaWiersz>
        </tns:Fa>
      </tns:Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      assert attrs.seller_nip == "7191575524"
      assert attrs.seller == "Namespaced Seller"
      assert attrs.invoice_identifier == "NS/2026/001"
      assert attrs.issue_date == ~D[2026-03-06]
      assert Decimal.equal?(Money.to_decimal(attrs.amount), Decimal.new("123.45"))
      assert attrs.payment_method == :bank_transfer
      assert attrs.split_payment
      assert [%{name: "Service A", quantity: 2.0, price: 10.0}] = attrs.items_list
    end

    test "parses namespaced input with alternate prefix" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <foo:Faktura xmlns:foo="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <foo:Podmiot1>
          <foo:DaneIdentyfikacyjne>
            <foo:NIP>8000000000</foo:NIP>
            <foo:Nazwa>Other Prefix Seller</foo:Nazwa>
          </foo:DaneIdentyfikacyjne>
          <foo:Adres>
            <foo:KodKraju>PL</foo:KodKraju>
            <foo:AdresL1>Other Prefix Address</foo:AdresL1>
          </foo:Adres>
        </foo:Podmiot1>
        <foo:Fa>
          <foo:KodWaluty>EUR</foo:KodWaluty>
          <foo:P_1>2026-02-10</foo:P_1>
          <foo:P_2>RND/2026/002</foo:P_2>
          <foo:P_15>50.00</foo:P_15>
          <foo:RodzajFaktury>VAT</foo:RodzajFaktury>
          <foo:Platnosc>
            <foo:FormaPlatnosci>1</foo:FormaPlatnosci>
          </foo:Platnosc>
        </foo:Fa>
      </foo:Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      assert attrs.seller_nip == "8000000000"
      assert attrs.seller == "Other Prefix Seller"
      assert attrs.invoice_identifier == "RND/2026/002"
      assert attrs.issue_date == ~D[2026-02-10]
      assert Decimal.equal?(Money.to_decimal(attrs.amount), Decimal.new("50.00"))
      assert attrs.payment_method == :cash
      assert attrs.split_payment == nil
    end

    test "reads what was paid before the invoice was issued and whose account it is to be paid to" do
      parse = fn payment ->
        {:ok, attrs} =
          InvoiceParser.parse("""
          <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
            <Podmiot1><DaneIdentyfikacyjne><NIP>1234563218</NIP><Nazwa>Acme</Nazwa></DaneIdentyfikacyjne></Podmiot1>
            <Fa>
              <KodWaluty>PLN</KodWaluty><P_1>2026-12-01</P_1><P_2>FV/1</P_2><P_15>123.00</P_15>
              <RodzajFaktury>VAT</RodzajFaktury>
              <Platnosc>#{payment}</Platnosc>
            </Fa>
          </Faktura>
          """)

        {Decimal.to_string(attrs.paid_before_issue), attrs.account_number, attrs.account_swift, attrs.account_is_factors}
      end

      part = fn amount ->
        "<ZaplataCzesciowa><KwotaZaplatyCzesciowej>#{amount}</KwotaZaplatyCzesciowej><DataZaplatyCzesciowej>2026-11-30</DataZaplatyCzesciowej></ZaplataCzesciowa>"
      end

      seller = "<RachunekBankowy><NrRB>61109010140000071219812874</NrRB></RachunekBankowy>"

      factor =
        "<RachunekBankowyFaktora><NrRB>50102013300000210201234567</NrRB><SWIFT>BPKOPLPW</SWIFT></RachunekBankowyFaktora>"

      assert parse.("") == {"0", nil, nil, nil}

      assert parse.("<Zaplacono>1</Zaplacono><DataZaplaty>2026-11-30</DataZaplaty>" <> seller) ==
               {"123.00", "61109010140000071219812874", nil, false}

      # The mark tells whether the parts are all of it (2) or not (1).
      assert {"40.50", nil, nil, nil} =
               parse.(
                 "<ZnacznikZaplatyCzesciowej>1</ZnacznikZaplatyCzesciowej>" <>
                   part.("30.00") <> part.("10.50")
               )

      assert {"123.00", nil, nil, nil} =
               parse.(
                 "<ZnacznikZaplatyCzesciowej>2</ZnacznikZaplatyCzesciowej>" <>
                   part.("100.00") <> part.("23.00")
               )

      assert parse.(seller <> factor) == {"0", "50102013300000210201234567", "BPKOPLPW", true}
    end

    test "handles all FormaPlatnosci codes" do
      for {code, expected} <- [
            {"1", :cash},
            {"2", :card},
            {"3", :voucher},
            {"4", :check},
            {"5", :loan},
            {"6", :bank_transfer},
            {"7", :mobile}
          ] do
        xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
          <Podmiot1>
            <DaneIdentyfikacyjne>
              <NIP>1234567890</NIP>
              <Nazwa>Test</Nazwa>
            </DaneIdentyfikacyjne>
            <Adres>
              <KodKraju>PL</KodKraju>
              <AdresL1>Addr</AdresL1>
            </Adres>
          </Podmiot1>
          <Fa>
            <KodWaluty>PLN</KodWaluty>
            <P_1>2025-01-01</P_1>
            <P_2>INV/001</P_2>
            <P_15>100</P_15>
            <RodzajFaktury>VAT</RodzajFaktury>
            <Platnosc>
              <FormaPlatnosci>#{code}</FormaPlatnosci>
            </Platnosc>
          </Fa>
        </Faktura>
        """

        assert {:ok, attrs} = InvoiceParser.parse(xml)
        assert attrs.payment_method == expected, "Expected #{expected} for code #{code}"
      end
    end

    test "reads the bank account number and its SWIFT code" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Acme Sp. z o.o.</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>ul. Przykładowa 1, 00-001 Warszawa</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2026-03-06</P_1>
          <P_2>FV/1/2026</P_2>
          <P_15>123.00</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
          <Platnosc>
            <FormaPlatnosci>6</FormaPlatnosci>
            <RachunekBankowy>
              <NrRB>PL61109010140000071219812874</NrRB>
              <SWIFT>WBKPPLPP</SWIFT>
              <NazwaBanku>Bank Przykładowy</NazwaBanku>
            </RachunekBankowy>
          </Platnosc>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)
      assert attrs.account_number == "PL61109010140000071219812874"
      assert attrs.account_swift == "WBKPPLPP"
    end

    test "takes the SWIFT code of the account it reads, not of another one" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne><NIP>1234567890</NIP><Nazwa>Acme Sp. z o.o.</Nazwa></DaneIdentyfikacyjne>
          <Adres><KodKraju>PL</KodKraju><AdresL1>ul. Przykładowa 1</AdresL1></Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2026-03-06</P_1>
          <P_2>FV/2/2026</P_2>
          <P_15>123.00</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
          <Platnosc>
            <RachunekBankowy><NrRB>PL61109010140000071219812874</NrRB></RachunekBankowy>
            <RachunekBankowy><NrRB>DE89370400440532013000</NrRB><SWIFT>COBADEFFXXX</SWIFT></RachunekBankowy>
          </Platnosc>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)
      assert attrs.account_number == "PL61109010140000071219812874"
      assert is_nil(attrs.account_swift)
    end

    @tag capture_log: true
    test "returns error for invalid XML" do
      assert {:error, _} = InvoiceParser.parse("not xml at all")
    end

    test "handles XML with no Platnosc section" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>9999999999</NIP>
            <Nazwa>No Payment Seller</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Some Address</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>EUR</KodWaluty>
          <P_1>2025-06-15</P_1>
          <P_2>EUR/2025/001</P_2>
          <P_15>250.50</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
          <FaWiersz>
            <NrWierszaFa>1</NrWierszaFa>
            <P_7>First item</P_7>
            <P_8B>3</P_8B>
            <P_9A>50.00</P_9A>
          </FaWiersz>
          <FaWiersz>
            <NrWierszaFa>2</NrWierszaFa>
            <P_7>Second item</P_7>
            <P_8B>2</P_8B>
            <P_9A>25.25</P_9A>
          </FaWiersz>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      # No payment fields
      assert is_nil(attrs.payment_method)
      assert is_nil(attrs.account_number)
      assert is_nil(attrs.account_swift)

      # Core fields work
      assert attrs.seller_nip == "9999999999"
      assert Money.to_currency_code(attrs.amount) == :EUR
      assert attrs.issue_date == ~D[2025-06-15]
      assert attrs.sale_date == ~D[2025-06-15]
      assert attrs.due_date == ~D[2025-06-15]
      assert Decimal.equal?(Money.to_decimal(attrs.amount), Decimal.new("250.50"))
    end

    test "extracts explicit sale_date from P_6" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1111111111</NIP>
            <Nazwa>Test</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Addr</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2025-03-15</P_1>
          <P_6>2025-03-10</P_6>
          <P_2>SALE/001</P_2>
          <P_15>1000</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
          <FaWiersz>
            <NrWierszaFa>1</NrWierszaFa>
            <P_7>Service provided</P_7>
            <P_8B>1</P_8B>
            <P_9A>1000</P_9A>
          </FaWiersz>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      # issue_date is P_1
      assert attrs.issue_date == ~D[2025-03-15]
      # sale_date is P_6 (different from issue_date)
      assert attrs.sale_date == ~D[2025-03-10]
    end

    test "takes the sale date its lines state when it states none" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test Seller</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Test Address</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2026-04-02</P_1>
          <P_2>FV/7/2026</P_2>
          <P_15>246.00</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
          <FaWiersz>
            <NrWierszaFa>1</NrWierszaFa>
            <P_6A>2026-03-31</P_6A>
            <P_7>Usługa</P_7>
            <P_8B>1</P_8B>
            <P_9A>123.00</P_9A>
          </FaWiersz>
          <FaWiersz>
            <NrWierszaFa>2</NrWierszaFa>
            <P_6A>2026-03-31</P_6A>
            <P_7>Usługa dodatkowa</P_7>
            <P_8B>1</P_8B>
            <P_9A>123.00</P_9A>
          </FaWiersz>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      assert attrs.issue_date == ~D[2026-04-02]
      assert attrs.sale_date == ~D[2026-03-31]
    end

    test "takes a periodic invoice's sale date from the end of its period" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test Seller</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Test Address</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2026-04-02</P_1>
          <P_2>FV/8/2026</P_2>
          <OkresFa>
            <P_6_Od>2026-03-01</P_6_Od>
            <P_6_Do>2026-03-31</P_6_Do>
          </OkresFa>
          <P_15>123.00</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      assert attrs.issue_date == ~D[2026-04-02]
      assert attrs.sale_date == ~D[2026-03-31]
    end

    test "takes an advance invoice's sale date from its payments" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test Seller</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Test Address</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2026-04-02</P_1>
          <P_2>FV/9/2026</P_2>
          <P_15>123.00</P_15>
          <RodzajFaktury>ZAL</RodzajFaktury>
          <ZaliczkaCzesciowa>
            <P_6Z>2026-03-31</P_6Z>
            <P_15Z>100.00</P_15Z>
          </ZaliczkaCzesciowa>
          <ZaliczkaCzesciowa>
            <P_6Z>2026-03-31</P_6Z>
            <P_15Z>23.00</P_15Z>
          </ZaliczkaCzesciowa>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)

      assert attrs.issue_date == ~D[2026-04-02]
      assert attrs.sale_date == ~D[2026-03-31]
      assert Decimal.eq?(attrs.paid_before_issue, 123)
    end

    test "takes an advance invoice for paid when it states the day of the payment" do
      xml = fn payment_day ->
        """
        <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
          <Podmiot1><DaneIdentyfikacyjne><NIP>1234563218</NIP><Nazwa>Acme</Nazwa></DaneIdentyfikacyjne></Podmiot1>
          <Fa>
            <KodWaluty>PLN</KodWaluty><P_1>2026-04-02</P_1><P_2>ZAL/1</P_2>#{payment_day}<P_15>123.00</P_15>
            <RodzajFaktury>ZAL</RodzajFaktury>
          </Fa>
        </Faktura>
        """
      end

      assert {:ok, received} = InvoiceParser.parse(xml.("<P_6>2026-03-31</P_6>"))
      assert Decimal.eq?(received.paid_before_issue, 123)
      assert {:ok, expected} = InvoiceParser.parse(xml.(""))
      assert Decimal.eq?(expected.paid_before_issue, 0)
    end

    test "extracts original invoice KSeF number for correction invoices" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test Seller</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Test Address</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2025-04-01</P_1>
          <P_2>KOR/001</P_2>
          <P_15>-10.00</P_15>
          <RodzajFaktury>KOR</RodzajFaktury>
          <DaneFaKorygowanej>
            <NrKSeFFaKorygowanej>KSEF-ORIGINAL-123</NrKSeFFaKorygowanej>
          </DaneFaKorygowanej>
        </Fa>
      </Faktura>
      """

      assert {:ok, attrs} = InvoiceParser.parse(xml)
      assert attrs.original_invoice_ksef_number == "KSEF-ORIGINAL-123"

      # Without TerminPlatnosci the corrected invoice's term stands, so none is made up.
      assert is_nil(attrs.due_date)

      collective =
        String.replace(
          xml,
          "</DaneFaKorygowanej>",
          "</DaneFaKorygowanej><DaneFaKorygowanej><NrKSeFFaKorygowanej>KSEF-ORIGINAL-456</NrKSeFFaKorygowanej></DaneFaKorygowanej>"
        )

      assert {:ok, attrs} = InvoiceParser.parse(collective)
      assert is_nil(attrs.original_invoice_ksef_number)
      assert attrs.due_date == ~D[2025-04-01]

      # One of the corrected invoices outside KSeF makes it collective all the same.
      with_outside =
        String.replace(
          xml,
          "</DaneFaKorygowanej>",
          "</DaneFaKorygowanej><DaneFaKorygowanej><NrKSeFN>1</NrKSeFN></DaneFaKorygowanej>"
        )

      assert {:ok, %{original_invoice_ksef_number: nil}} = InvoiceParser.parse(with_outside)
    end

    test "reads an advance invoice's items from its order" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test Seller</Nazwa>
          </DaneIdentyfikacyjne>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2026-12-01</P_1>
          <P_2>FZ/1/12/2026</P_2>
          <P_15>121.77</P_15>
          <RodzajFaktury>ZAL</RodzajFaktury>
          <Platnosc>
            <Zaplacono>1</Zaplacono>
            <DataZaplaty>2026-12-01</DataZaplaty>
            <FormaPlatnosci>2</FormaPlatnosci>
          </Platnosc>
          <Zamowienie>
            <WartoscZamowienia>121.77</WartoscZamowienia>
            <ZamowienieWiersz>
              <NrWierszaZam>1</NrWierszaZam>
              <P_7Z>Abonament</P_7Z>
              <P_8BZ>1</P_8BZ>
              <P_9AZ>99.00</P_9AZ>
            </ZamowienieWiersz>
          </Zamowienie>
        </Fa>
      </Faktura>
      """

      assert {:ok,
              %{
                invoice_type: :zal,
                items_list: [%{name: "Abonament", quantity: 1.0, price: 99.0}]
              }} =
               InvoiceParser.parse(xml)
    end

    test "returns error for unknown invoice type" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Addr</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2025-01-01</P_1>
          <P_2>INV/001</P_2>
          <P_15>100</P_15>
          <RodzajFaktury>UNKNOWN</RodzajFaktury>
        </Fa>
      </Faktura>
      """

      assert {:error, error} = InvoiceParser.parse(xml)
      assert error =~ "Unknown FA(3) invoice type"
    end

    test "returns error for unknown payment method code" do
      xml = """
      <?xml version="1.0" encoding="utf-8"?>
      <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
        <Podmiot1>
          <DaneIdentyfikacyjne>
            <NIP>1234567890</NIP>
            <Nazwa>Test</Nazwa>
          </DaneIdentyfikacyjne>
          <Adres>
            <KodKraju>PL</KodKraju>
            <AdresL1>Addr</AdresL1>
          </Adres>
        </Podmiot1>
        <Fa>
          <KodWaluty>PLN</KodWaluty>
          <P_1>2025-01-01</P_1>
          <P_2>INV/001</P_2>
          <P_15>100</P_15>
          <RodzajFaktury>VAT</RodzajFaktury>
          <Platnosc>
            <FormaPlatnosci>99</FormaPlatnosci>
          </Platnosc>
        </Fa>
      </Faktura>
      """

      assert {:error, error} = InvoiceParser.parse(xml)
      assert error =~ "Unknown FA(3) payment method code"
    end
  end
end
