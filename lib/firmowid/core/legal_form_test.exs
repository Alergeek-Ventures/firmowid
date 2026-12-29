defmodule Firmowid.Core.LegalFormTest do
  use ExUnit.Case, async: true

  alias Firmowid.Core.LegalForm

  test "every legal form a name ends in is written as its abbreviation, with the note on the company after it" do
    cases = [
      {"ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ", "ACME sp. z o.o."},
      {"Acme Sp. z o.o.", "Acme sp. z o.o."},
      {"Acme SP Z OO", "Acme sp. z o.o."},
      {"Acme sp. z o. o.", "Acme sp. z o.o."},
      {"ACME SPÓŁKA AKCYJNA", "ACME S.A."},
      {"Acme SA", "Acme S.A."},
      {"Acme S.A", "Acme S.A."},
      {"ACME PROSTA SPÓŁKA AKCYJNA", "ACME P.S.A."},
      {"Acme P.S.A", "Acme P.S.A."},
      {"ACME SPÓŁKA JAWNA", "ACME sp.j."},
      {"Acme sp. j.", "Acme sp.j."},
      {"ACME SPÓŁKA PARTNERSKA", "ACME sp.p."},
      {"Acme Sp.p.", "Acme sp.p."},
      {"ACME SPÓŁKA KOMANDYTOWA", "ACME sp.k."},
      {"Acme sp k", "Acme sp.k."},
      {"ACME SPÓŁKA KOMANDYTOWO-AKCYJNA", "ACME S.K.A."},
      {"Acme S. K. A.", "Acme S.K.A."},
      {"ACME SPÓŁKA CYWILNA", "ACME s.c."},
      {"Acme S.C.", "Acme s.c."},
      # A doubled or a non-breaking space between the words, and letters typed as a base and a mark (NFD).
      {"Acme spółka  z ograniczoną  odpowiedzialnością", "Acme sp. z o.o."},
      {"Acme spółka z\u00A0ograniczoną odpowiedzialnością", "Acme sp. z o.o."},
      {String.normalize("Acme spółka z ograniczoną odpowiedzialnością", :nfd), "Acme sp. z o.o."},
      # Several forms, each written out.
      {"ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ SPÓŁKA KOMANDYTOWA", "ACME sp. z o.o. sp.k."},
      {"Acme Sp. z o.o. Sp. k.", "Acme sp. z o.o. sp.k."},
      {"ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ SPÓŁKA KOMANDYTOWO-AKCYJNA", "ACME sp. z o.o. S.K.A."},
      # The note on the company's state stays, after the forms.
      {"ACME SPÓŁKA AKCYJNA W LIKWIDACJI", "ACME S.A. w likwidacji"},
      {"Acme sp. z o.o. w upadłości", "Acme sp. z o.o. w upadłości"},
      {"ACME SPÓŁKA JAWNA W RESTRUKTURYZACJI", "ACME sp.j. w restrukturyzacji"},
      {"ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ SPÓŁKA KOMANDYTOWA W LIKWIDACJI",
       "ACME sp. z o.o. sp.k. w likwidacji"},
      {"Acme SPÓŁKA JAWNA W UPADŁOŚCI LIKWIDACYJNEJ", "Acme sp.j. w upadłości likwidacyjnej"},
      # A note with no form before it is part of the name.
      {"Acme W LIKWIDACJI", "Acme W LIKWIDACJI"},
      {"BIURO POMOCY W ORGANIZACJI", "BIURO POMOCY W ORGANIZACJI"},
      # Letters alone, without dots, are not read as a form, but for `SA` in capitals.
      {"Akademia Psa", "Akademia Psa"},
      {"Acme sa", "Acme sa"},
      {"Hotel Ska", "Hotel Ska"},
      {"Biuro SC", "Biuro SC"},
      {"Sklep Sa", "Sklep Sa"},
      # A word of the name that only looks like a form is left alone; so is a name without one.
      {"Sa Pa Hotel", "Sa Pa Hotel"},
      {"Spółka Akcyjna Marcin Nowak", "Spółka Akcyjna Marcin Nowak"},
      {"Acme", "Acme"}
    ]

    for {name, abbreviated} <- cases do
      assert LegalForm.abbreviate(name) == abbreviated, name
      # An abbreviated name is already as it should be.
      assert LegalForm.abbreviate(abbreviated) == abbreviated, abbreviated
    end
  end

  test "the card splits the plain name from the whole string of legal forms and the note after it" do
    assert LegalForm.split("ACME sp. z o.o. sp.k. W LIKWIDACJI") ==
             %{base_name: "ACME", legal_form: "sp. z o.o. sp.k. w likwidacji"}

    assert LegalForm.split("ACME S.A.") == %{base_name: "ACME", legal_form: "S.A."}

    assert LegalForm.split("Acme spółka cywilna") == %{
             base_name: "Acme",
             legal_form: "spółka cywilna"
           }

    assert LegalForm.split("Acme") == %{base_name: "Acme", legal_form: nil}
    assert LegalForm.split("Costa Sa Pa") == %{base_name: "Costa Sa Pa", legal_form: nil}
  end

  test "only the two kinds the income tax tells apart are a company's legal form, the others stay in its name" do
    assert LegalForm.kind("sp. z o.o.") == :limited_company
    assert LegalForm.kind("Sp. z o.o.") == :limited_company
    assert LegalForm.kind("s.c.") == :civil_partnership
    assert LegalForm.kind("S.A.") == nil
    assert LegalForm.kind("sp. z o.o. sp.k.") == nil
    assert LegalForm.kind("sp. z o.o. w likwidacji") == :limited_company
    assert LegalForm.kind("s.c. w upadłości") == :civil_partnership
    assert LegalForm.kind(nil) == nil
  end
end
