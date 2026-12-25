defmodule Firmowid.Taxes.ProjectRecordTest do
  @moduledoc "Checks a project's year laid out for a tax adviser: shares, corrections, hours and gaps."
  use ExUnit.Case, async: true

  alias Firmowid.Taxes.ProjectRecord

  test "a year lists the project's share of each document, hours by person and what is missing" do
    shared = sale("FV/1/2026", ~D[2026-01-15], "10000.00", [tag("app", "3"), tag("other", "1")])

    correction =
      "KOR/1/2026"
      |> sale(~D[2026-02-10], "8000.00", [])
      |> Map.merge(%{
        ksef_invoice_kind: :kor,
        correction_effect: :issue_date,
        corrected_invoice_id: shared.id,
        corrected_invoice: Map.put(shared, :corrections, [])
      })

    hosting = cost("HOST/01", ~D[2026-01-20], "-1230.00", "230.00", [tag("app")])

    refund = %{
      cost("HOST/01/K1", ~D[2026-02-20], "123.00", "-23.00", [])
      | original_invoice: hosting
    }

    second_refund = %{
      cost("HOST/01/K2", ~D[2026-03-20], "61.50", "-11.50", [])
      | original_invoice: refund
    }

    rows =
      ProjectRecord.build(%{
        tag_definition_id: "app",
        project_id: "project-app",
        year: 2026,
        organization: %{is_vat_payer: true, legal_form: :limited_company},
        sales_invoices: [
          shared,
          correction,
          sale("FV/2/2026", ~D[2026-03-05], "4000.00", [tag("app")])
        ],
        cost_invoices: [
          hosting,
          refund,
          second_refund,
          cost("=KSIĄŻKA", ~D[2026-02-03], "-100.00", "5.00", []),
          cost("LIC/7", ~D[2026-02-17], "-615.00", nil, [tag("app")]),
          cost("STARY/1", ~D[2025-12-30], "-123.00", "23.00", [tag("app")])
        ],
        sessions: [
          session("Anna Nowak", ~U[2026-01-08 08:00:00Z], 6, "project-app"),
          session("Anna Nowak", ~U[2026-01-09 08:00:00Z], 2, "project-other"),
          session("Jan Kowalski", ~U[2026-01-09 08:00:00Z], 8, "project-other"),
          session("Anna Nowak", ~U[2026-02-11 08:00:00Z], 7.5, "project-app"),
          %{session("Anna Nowak", ~U[2026-02-12 08:00:00Z], 1, "project-app") | end_datetime: nil}
        ]
      })

    assert ProjectRecord.to_csv(rows) ==
             String.replace(
               """
               Zestawienie do omówienia z doradcą
               Miesiąc,Dokument lub osoba,Przychód netto (PLN),Koszt netto (PLN),Godziny w projekcie,Wszystkie godziny,Uwaga
               2026-01,FV/1/2026,7500.00,,,,
               2026-01,HOST/01,,1000.00,,,
               2026-01,Anna Nowak,,,6.00,8.00,
               2026-01,Razem,7500.00,1000.00,6.00,8.00,
               2026-02,KOR/1/2026,-1500.00,,,,
               2026-02,HOST/01/K1,,-100.00,,,
               2026-02,'=KSIĄŻKA,,,,,Faktura bez projektu
               2026-02,LIC/7,,615.00,,,"Brak kwoty VAT, koszt brutto"
               2026-02,Anna Nowak,,,7.50,7.50,
               2026-02,Razem,-1500.00,515.00,7.50,7.50,
               2026-03,FV/2/2026,4000.00,,,,
               2026-03,HOST/01/K2,,-50.00,,,
               2026-03,,,,,,Przychód bez godzin
               2026-03,Razem,4000.00,-50.00,0.00,0.00,
               "Nie ujęto wypłat, składek, delegacji ani przelewów bez faktury. To nie jest gotowa ewidencja podatkowa."
               """,
               "\n",
               "\r\n"
             )
  end

  defp sale(number, date, net, tags) do
    %{
      id: number,
      invoice_number: number,
      ksef_invoice_kind: :vat,
      currency: "PLN",
      sale_date: date,
      issue_date: date,
      net_value: Decimal.new(net),
      corrected_invoice_id: nil,
      entity_tags: tags
    }
  end

  defp cost(number, date, amount, vat, tags) do
    %{
      id: number,
      invoice_identifier: number,
      sale_date: date,
      issue_date: date,
      amount: Money.new!(:PLN, amount),
      vat_amount: vat && Decimal.new(vat),
      original_invoice: nil,
      entity_tags: tags
    }
  end

  defp tag(id, weight \\ nil) do
    %{
      kind: :project,
      tag_definition_id: id,
      weight: weight && Decimal.new(weight),
      tag_definition: %{name: id, color: "#000000", overhead: false}
    }
  end

  defp session(person, start, hours, project_id) do
    seconds = round(hours * 3600)

    %{
      member_id: person,
      member: %{display_name: person},
      project_id: project_id,
      start_datetime: start,
      end_datetime: DateTime.shift(start, second: seconds),
      duration: seconds
    }
  end
end
