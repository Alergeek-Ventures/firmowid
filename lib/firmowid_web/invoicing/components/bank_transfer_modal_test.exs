defmodule FirmowidWeb.Invoicing.Components.BankTransferModalTest do
  @moduledoc "Checks the copyable transfer fields and that imported invoice text remains data in them."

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

    assert [^value, ^value, ^value, ^value, ^value, ^value, ^value, "123.45", "PLN"] =
             LazyHTML.attribute(buttons, "data-copy-text")

    # The clipboard hook copies the attribute; no inline handler is rendered.
    assert LazyHTML.attribute(buttons, "phx-hook") == List.duplicate("CopyToClipboard", 9)
    assert LazyHTML.attribute(buttons, "onclick") == []
  end

  test "copies each detail of a KSeF cost invoice separately, without the scan reminder" do
    invoice = %{
      effective_seller: "Acme Sp. z o.o.",
      effective_seller_nip: "1234567890",
      effective_seller_address: "ul. Przykładowa 1, 00-001 Warszawa",
      effective_account_number: "PL00000000000000000000000000",
      effective_account_swift: "WBKPPLPP",
      invoice_identifier: "FV/1/2026",
      ksef_number: "1234567890-20260101-0123456789AB-CD",
      invoice_source: "ksef",
      effective_amount: Money.new(:PLN, "-123.45")
    }

    assert copy_fields(invoice) == [
             {"Odbiorca", "Acme Sp. z o.o."},
             {"NIP", "1234567890"},
             {"Adres", "ul. Przykładowa 1, 00-001 Warszawa"},
             {"Rachunek", "PL00000000000000000000000000"},
             {"SWIFT", "WBKPPLPP"},
             {"Tytuł", "FV/1/2026"},
             {"Numer KSeF", "1234567890-20260101-0123456789AB-CD"},
             {"Kwota", "123.45"},
             {"Waluta", "PLN"}
           ]

    refute render_modal(invoice) =~ "bank-transfer-verify-alert"
  end

  test "leaves out missing details and reminds to verify a cost invoice read from a scan" do
    invoice = %{
      effective_seller: "Acme Sp. z o.o.",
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
             ["Odbiorca", "Rachunek", "Tytuł", "Kwota", "Waluta"]

    assert render_modal(invoice) =~ "bank-transfer-verify-alert"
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
end
