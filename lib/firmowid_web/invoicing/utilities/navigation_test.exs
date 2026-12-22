defmodule FirmowidWeb.Invoicing.Utilities.NavigationTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias FirmowidWeb.Invoicing.Utilities.Navigation

  test "parse_return_target/1 returns a typed invoicing index target" do
    assert Navigation.parse_return_target("/fakturowanie?miesiac=2026-01-15&filtr=faktury") ==
             {:invoicing_index, %{month: ~D[2026-01-15], filter: :invoices, subfilter: nil}}
  end

  test "return_to_path/1 rebuilds an allowlisted invoicing path" do
    assert Navigation.return_to_path("/fakturowanie?miesiac=2026-01-15&filtr=faktury") ==
             "/fakturowanie?miesiac=2026-01-01&filtr=faktury"
  end

  test "return_to_path/1 rebuilds an allowlisted transaction details path" do
    return_to =
      Navigation.transaction_show_path(
        "tx-123",
        "/fakturowanie?miesiac=2026-01-15&filtr=faktury"
      )

    assert Navigation.return_to_path(return_to) ==
             "/transakcje/tx-123?powrot_do=%2Ffakturowanie%3Fmiesiac%3D2026-01-01%26filtr%3Dfaktury"
  end

  test "transaction_show_path/2 preserves an allowlisted return destination" do
    assert Navigation.transaction_show_path(
             "tx-123",
             "/fakturowanie?miesiac=2026-01-01&filtr=transakcje"
           ) ==
             "/transakcje/tx-123?powrot_do=%2Ffakturowanie%3Fmiesiac%3D2026-01-01%26filtr%3Dtransakcje"
  end

  test "transaction_show_path/2 accepts typed return targets" do
    return_target =
      {:invoicing_index, %{month: ~D[2026-01-15], filter: :transactions, subfilter: nil}}

    assert Navigation.transaction_show_path("tx-123", return_target) ==
             "/transakcje/tx-123?powrot_do=%2Ffakturowanie%3Fmiesiac%3D2026-01-01%26filtr%3Dtransakcje"
  end

  test "sales invoice navigation helpers preserve nested return destinations" do
    return_to =
      Navigation.transaction_show_path(
        "tx-123",
        "/fakturowanie?miesiac=2026-01-01&filtr=transakcje"
      )

    assert Navigation.sales_invoice_show_path("inv-123", return_to) ==
             "/sprzedazowe/inv-123?powrot_do=#{URI.encode_www_form(return_to)}"

    assert Navigation.sales_invoice_edit_path("inv-123", return_to) ==
             "/sprzedazowe/inv-123/edytuj?powrot_do=#{URI.encode_www_form(return_to)}"

    assert Navigation.sales_invoice_summary_path("inv-123", return_to) ==
             "/sprzedazowe/inv-123/podsumowanie?powrot_do=#{URI.encode_www_form(return_to)}"

    assert Navigation.cost_invoice_show_path("inv-123", return_to) ==
             "/kosztowe/inv-123?powrot_do=#{URI.encode_www_form(return_to)}"
  end

  test "transaction_show_path/2 omits empty return destinations" do
    assert Navigation.transaction_show_path("tx-123", nil) == "/transakcje/tx-123"
    assert Navigation.transaction_show_path("tx-123", "") == "/transakcje/tx-123"
  end

  test "return_to_path/1 rebuilds an allowlisted analysis path" do
    return_to =
      "/analiza?od=2026-01-01&do=2026-12-01&miesiac=2026-03-01&tagi=projekt%3Aabc%2Cfirma"

    assert Navigation.return_to_path(return_to) == return_to

    assert Navigation.cost_invoice_show_path("inv-123", return_to) ==
             "/kosztowe/inv-123?powrot_do=#{URI.encode_www_form(return_to)}"
  end

  test "return_to_path/1 rejects non-allowlisted destinations" do
    assert Navigation.return_to_path("https://example.com/analiza") == nil
    assert Navigation.return_to_path("//example.com/analiza") == nil
    assert Navigation.return_to_path("https://example.com") == nil
    assert Navigation.return_to_path("/sprzedazowe?karta=wszystkie") == nil
    assert Navigation.return_to_path("/fakturowanie?miesiac=2026-01-01") == nil

    assert Navigation.return_to_path("/transakcje/tx-123?powrot_do=#{URI.encode_www_form("https://example.com")}") == nil
  end
end
