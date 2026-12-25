defmodule FirmowidWeb.Invoicing.Components.BankTransferModalTest do
  @moduledoc "Checks the copyable transfer fields, their sections, and that imported invoice text remains data in them."

  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias FirmowidWeb.Invoicing.Components.BankTransferModal

  test "quotes, markup and newlines stay in data attributes, not executable JavaScript" do
    value = "O'Connor');window.__invoice_xss = true;//\n<img src=x onerror=alert(1)>"

    html =
      render_component(BankTransferModal, %{
        id: "transfer-test",
        invoice: %{
          effective_seller: value,
          effective_seller_nip: value,
          effective_seller_address: value,
          effective_account_number: value,
          effective_account_swift: value,
          invoice_identifier: value,
          ksef_number: value,
          invoice_source: "ksef",
          effective_amount: Money.new(:PLN, "123.45")
        }
      })

    document = LazyHTML.from_fragment(html)
    buttons = LazyHTML.query(document, "[data-copy-text]")
    assert Enum.empty?(LazyHTML.query(document, "img, script"))

    # The title joins both numbers, cut to the 140 characters a bank takes.
    title = String.slice("#{value}, #{value}", 0, 140)

    assert ["123.45", "PLN", ^title, ^value, ^value, ^value, ^value, ^value, ^value] =
             LazyHTML.attribute(buttons, "data-copy-text")

    # The clipboard hook copies the attribute; no inline handler is rendered.
    assert LazyHTML.attribute(buttons, "phx-hook") == List.duplicate("CopyToClipboard", 9)
    assert LazyHTML.attribute(buttons, "onclick") == []
  end

  test "copies each detail of a KSeF cost invoice separately, in invoice, bank and counterparty sections" do
    invoice = %{
      effective_seller: "Acme Sp. z o.o.",
      effective_seller_nip: "1234567890",
      effective_seller_address: "ul. Przykładowa 1, 00-001 Warszawa",
      effective_account_number: "61109010140000071219812874",
      effective_account_swift: "WBKPPLPP",
      invoice_identifier: "FV/1/2026",
      ksef_number: "1234567890-20260101-0123456789AB-CD",
      invoice_source: "ksef",
      effective_amount: Money.new(:PLN, "-123.45")
    }

    assert copy_fields(invoice) == [
             {"Kwota", "123.45"},
             {"Waluta", "PLN"},
             {"Tytuł", "1234567890-20260101-0123456789AB-CD, FV/1/2026"},
             {"Rachunek", "61109010140000071219812874"},
             {"SWIFT", "WBKPPLPP"},
             {"Odbiorca", "Acme Sp. z o.o."},
             {"NIP", "1234567890"},
             {"Adres", "ul. Przykładowa 1, 00-001 Warszawa"},
             {"Numer KSeF", "1234567890-20260101-0123456789AB-CD"}
           ]

    assert section_copies(invoice) == %{
             "transfer-invoice" => [
               "123.45",
               "PLN",
               "1234567890-20260101-0123456789AB-CD, FV/1/2026"
             ],
             "transfer-bank" => ["61109010140000071219812874", "WBKPPLPP"],
             "transfer-counterparty" => [
               "Acme Sp. z o.o.",
               "1234567890",
               "ul. Przykładowa 1, 00-001 Warszawa",
               "1234567890-20260101-0123456789AB-CD"
             ]
           }

    # KSeF stores a bare NRB; it shows as printed, with the check digits apart.
    html = render_modal(invoice)
    assert html =~ "61 1090 1014 0000 0712 1981 2874"
    assert html =~ "Santander Bank Polska"
    refute html =~ "bank-transfer-verify-alert"
    assert html =~ "transfer-title-note"
  end

  test "leaves out missing details and reminds to verify a cost invoice read from a scan" do
    invoice = %{
      effective_seller: "„ACME” SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ",
      effective_seller_nip: nil,
      effective_seller_address: nil,
      effective_account_number: "PL00000000000000000000000000",
      effective_account_swift: nil,
      invoice_identifier: "FV/1/2026",
      ksef_number: nil,
      invoice_source: "document",
      effective_amount: Money.new(:EUR, "-10.00")
    }

    assert invoice |> copy_fields() |> Enum.map(&elem(&1, 0)) ==
             ["Kwota", "Waluta", "Tytuł", "Rachunek", "Odbiorca"]

    # An unrecognized bank has no logo to open a section, so its account joins the invoice's.
    assert section_copies(invoice) == %{
             "transfer-invoice" => ["10.00", "EUR", "FV/1/2026", "PL00000000000000000000000000"],
             "transfer-counterparty" => ["„ACME” SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ"]
           }

    # Quotes and the legal form are left out of the counterparty's initials.
    assert invoice
           |> render_modal()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query("#transfer-counterparty [aria-hidden]")
           |> LazyHTML.text()
           |> String.trim() == "A"

    html = render_modal(invoice)
    assert html =~ "bank-transfer-verify-alert"
    refute html =~ "transfer-title-note"
  end

  defp render_modal(invoice), do: render_component(BankTransferModal, %{id: "transfer-test", invoice: invoice})

  defp copy_fields(invoice) do
    document = invoice |> render_modal() |> LazyHTML.from_fragment()

    labels =
      document
      |> LazyHTML.query("label")
      |> Enum.map(&LazyHTML.text/1)
      |> Enum.map(&String.trim/1)

    values =
      document |> LazyHTML.query("[data-copy-text]") |> LazyHTML.attribute("data-copy-text")

    Enum.zip(labels, values)
  end

  defp section_copies(invoice) do
    document = invoice |> render_modal() |> LazyHTML.from_fragment()

    for section <- ["transfer-invoice", "transfer-bank", "transfer-counterparty"],
        copies =
          LazyHTML.attribute(
            LazyHTML.query(document, "##{section} [data-copy-text]"),
            "data-copy-text"
          ),
        copies != [],
        into: %{},
        do: {section, copies}
  end
end
