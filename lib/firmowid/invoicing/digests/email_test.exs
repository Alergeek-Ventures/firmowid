defmodule Firmowid.Invoicing.Digests.EmailTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.Digests.Email

  describe "KSeF digest email rendering" do
    test "escapes invoice fields in HTML fragments" do
      invoice =
        invoice_with_sensitive_fields(%{
          seller_display_name: "<script>alert('seller')</script>",
          invoice_identifier: "<svg onload=alert(1)>",
          items_list: [%{name: "<img src=x onerror=alert(1)>", quantity: "<b>2</b>"}]
        })

      html = Email.render_html([invoice])

      assert html =~ "&lt;script&gt;"
      assert html =~ "&lt;img src=x onerror=alert(1)&gt;"
      assert html =~ "&lt;b&gt;2&lt;/b&gt;"
      assert html =~ "&lt;svg onload=alert(1)&gt;"
      refute html =~ "<script>"
      refute html =~ "<img src=x"
      refute html =~ "<svg onload="
    end

    test "single invoice shows the seller, amount, number, due date and transfer status" do
      user = %{email: "admin@example.com"}
      invoice = invoice_with_sensitive_fields(%{invoice_identifier: "FV-KSEF-2026-001"})

      assert {:ok, email} =
               Email.deliver_ksef_invoice_digest(user, [invoice],
                 invoice_summaries: %{
                   invoice.id => %{
                     top_suggestions: [%{booking_date_label: "wczoraj", score: 0.96}],
                     matched?: false
                   }
                 }
               )

      assert email.subject == "Nowa faktura w Firmowidzie"
      assert email.html_body =~ "<!doctype html>"

      for body <- [String.replace(email.html_body, "\u00A0", " "), email.text_body] do
        assert body =~ "Masz nową fakturę z KSeF"
        assert body =~ "W KSeF pojawiła się nowa faktura kosztowa."
        assert body =~ "Maksimumowy Sprzedawca"
        assert body =~ "Abonament workspace × 1 i 1 inna pozycja"
        assert body =~ "FV-KSEF-2026-001 · termin 15.12.2026"
        assert body =~ "9876,54"
        assert body =~ "Możliwy przelew"

        refute body =~ invoice.ksef_number
        refute body =~ invoice.seller_nip
      end
    end

    test "renders placeholders when optional values are absent" do
      user = %{email: "admin@example.com"}

      invoice =
        invoice_with_sensitive_fields(%{
          seller_display_name: nil,
          seller: nil,
          invoice_identifier: nil,
          due_date: nil,
          items_list: []
        })

      assert {:ok, email} = Email.deliver_ksef_invoice_digest(user, [invoice])

      for body <- [String.replace(email.html_body, "\u00A0", " "), email.text_body] do
        assert body =~ "(bez nazwy)"
        assert body =~ "Brak pozycji do podglądu"
        assert body =~ "Bez przelewu"
        refute body =~ "termin"
      end
    end

    test "list digest caps displayed invoices and words the transfer statuses" do
      user = %{email: "admin@example.com"}

      invoices =
        for seller <- ["Alpha", "Beta", "Gamma", "Delta"] do
          invoice_with_sensitive_fields(%{id: Ash.UUID.generate(), seller_display_name: seller})
        end

      [alpha, beta | _rest] = invoices

      assert {:ok, email} =
               Email.deliver_ksef_invoice_digest(user, invoices,
                 invoice_summaries: %{
                   alpha.id => %{top_suggestions: [%{booking_date_label: "dzisiaj", score: 0.94}]},
                   beta.id => %{matched?: true}
                 }
               )

      assert email.subject == "4 nowe faktury w Firmowidzie"

      for body <- [String.replace(email.html_body, "\u00A0", " "), email.text_body] do
        assert body =~ "Masz 4 nowe faktury z KSeF"
        assert body =~ "W KSeF pojawiły się 4 nowe faktury kosztowe."
        assert body =~ "Część nie ma jeszcze dopasowanego przelewu"
        assert body =~ "Alpha"
        assert body =~ "Gamma"
        refute body =~ "Delta"
        assert body =~ "Jeszcze 1 faktura czeka w Firmowidzie."
        assert body =~ "Możliwy przelew"
        assert body =~ "Przelew dopasowany"
        assert body =~ "Bez przelewu"
      end

      assert email.html_body =~ "Otwórz faktury w Firmowidzie"
    end

    test "a refund is not said to wait for a payment" do
      user = %{email: "admin@example.com"}
      amount = Money.new!("PLN", "270.00")

      refund =
        invoice_with_sensitive_fields(%{
          invoice_type: :roz,
          amount: amount,
          effective_amount: amount
        })

      cost = invoice_with_sensitive_fields(%{})

      correction = %{refund | id: Ash.UUID.generate(), invoice_type: :kor}

      assert {:ok, alone} = Email.deliver_ksef_invoice_digest(user, [refund])
      assert {:ok, mixed} = Email.deliver_ksef_invoice_digest(user, [refund, cost])

      assert {:ok, rest_paid} =
               Email.deliver_ksef_invoice_digest(user, [refund, cost], invoice_summaries: %{cost.id => %{matched?: true}})

      assert {:ok, corrected} = Email.deliver_ksef_invoice_digest(user, [correction])

      for {email, label, sentence} <- [
            {alone, "Oczekiwany zwrot", "Nie trzeba za nią płacić."},
            {corrected, "Korekta", "Nie trzeba za nią płacić."},
            {rest_paid, "Oczekiwany zwrot", "Za żadną z nich nie trzeba płacić."}
          ],
          body <- [String.replace(email.html_body, "\u00A0", " "), email.text_body] do
        assert body =~ label
        assert body =~ sentence
        refute body =~ "Bez przelewu"
        refute body =~ "zapłatę"
      end

      for body <- [String.replace(mixed.html_body, "\u00A0", " "), mixed.text_body] do
        assert body =~ "Oczekiwany zwrot"
        assert body =~ "Bez przelewu"

        assert body =~
                 "Żadna nie ma jeszcze dopasowanego przelewu, więc sprawdź, czy któraś nie czeka na zapłatę."
      end
    end
  end

  defp invoice_with_sensitive_fields(overrides) do
    Map.merge(
      %{
        id: Ash.UUID.generate(),
        seller_display_name: "Maksimumowy Sprzedawca",
        seller: "Fallback Seller",
        invoice_identifier: "FV-KSEF-SECRET-987654",
        ksef_number: "KSEF-SECRET-123456",
        seller_nip: "1234567890",
        invoice_type: :vat,
        amount: Money.new!("PLN", "-9876.54"),
        effective_amount: Money.new!("PLN", "-9876.54"),
        due_date: ~D[2026-12-15],
        items_list: [
          %{name: "Abonament workspace", quantity: 1},
          %{name: "Integracja KSeF", quantity: 2}
        ]
      },
      overrides
    )
  end
end
