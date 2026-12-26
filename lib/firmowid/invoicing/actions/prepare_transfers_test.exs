defmodule Firmowid.Invoicing.Actions.PrepareTransfersTest do
  @moduledoc "Checks the transfer titles and what the payer is told to check before paying."
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing

  # The example of the Ministry of Finance.
  @ksef_number "5265877635-20250826-0100001AF629-AF"
  @seller "5265877635"
  # Active VAT payers in the stub of the register; 1234563218 is exempt there.
  @payer "6161525811"
  @exempt "1234563218"

  test "with every number right it gives the title and nothing to check" do
    assert %{payer_vat_status: "active", payer_note: nil, transfers: [transfer]} =
             prepare(%{ksef_number: @ksef_number})

    assert %{transfer_title: @ksef_number <> ", FV/1/2027", notes: []} = transfer
  end

  test "numbers copied from a PDF are read with their odd spaces and line breaks" do
    assert %{transfers: [%{transfer_title: @ksef_number <> ", FV/1/ 2027", notes: []}]} =
             prepare(%{
               invoice_number: "FV/1/\n2027",
               ksef_number: " 5265877635-\u200B20250826-0100001af629-af\u00A0"
             })
  end

  test "a misread KSeF number or one of another seller stays out of the title" do
    assert %{transfers: [%{transfer_title: "FV/1/2027", notes: [misread]}]} =
             prepare(%{ksef_number: "5265877635-20250826-0100001AF628-AF"})

    assert misread =~ "misread"

    for number <- [@ksef_number, "5265877635-20250826-010000-1AF629-AF"] do
      assert %{transfers: [%{transfer_title: "FV/1/2027", notes: [other]}]} =
               prepare(%{ksef_number: number, seller_nip: @payer})

      assert other =~ @seller
    end
  end

  test "a number of KSeF 1.0 stays in the title and is not called misread" do
    number = "5265877635-20250826-010000-1AF629-AF"

    assert %{transfers: [%{transfer_title: title, notes: [note]}]} =
             prepare(%{ksef_number: number})

    assert title == number <> ", FV/1/2027"
    assert note =~ "cannot be checked"
    refute note =~ "misread"

    # KSeF 2.0 replaced it on 1 February 2026, so a later number with that hyphen is misread.
    assert %{transfers: [%{transfer_title: "FV/1/2027", notes: [later]}]} =
             prepare(%{ksef_number: "5265877635-20260201-010000-1AF629-AF"})

    assert later =~ "misread"
  end

  test "a missing KSeF number is noted only when both companies are active VAT payers" do
    assert %{transfers: [%{notes: [note]}]} = prepare(%{})
    assert note =~ "art. 108g"
    assert %{transfers: [%{notes: []}]} = prepare(%{}, @exempt)
    assert %{transfers: [%{notes: [seller]}]} = prepare(%{seller_nip: @exempt})
    assert seller =~ "not an active VAT payer"
  end

  test "a misread NIP is named once and does not hide or cause another note" do
    assert %{payer_note: "The payer's NIP is misread" <> _rest, transfers: [%{notes: [missing]}]} =
             prepare(%{}, "6161525812")

    assert missing =~ "art. 108g"

    assert %{transfers: [%{transfer_title: @ksef_number <> _number, notes: [seller]}]} =
             prepare(%{seller_nip: "5265877636", ksef_number: @ksef_number})

    assert seller =~ "seller's NIP is misread"
  end

  defp prepare(invoice, payer_nip \\ @payer) do
    invoice = Map.merge(%{seller_nip: @seller, invoice_number: "FV/1/2027"}, invoice)
    Invoicing.prepare_transfers!([invoice], %{payer_nip: payer_nip}, actor: nil)
  end
end
