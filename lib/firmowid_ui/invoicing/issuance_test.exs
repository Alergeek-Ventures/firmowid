defmodule FirmowidUI.Invoicing.IssuanceTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidUI.Invoicing.Issuance
  alias FirmowidWeb.Assistant.Components.Invoice, as: Card

  setup do
    user = admin_fixture()

    user.member.organization_id
    |> Firmowid.Core.get_organization!(actor: user, tenant: user.member.organization_id)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    %{scope: %Scope{actor: user, tenant: user.member.organization_id}}
  end

  test "the assistant's card issues and corrects a private person's invoice outside KSeF", %{
    scope: scope
  } do
    buyer = %{
      "buyer_type" => "individual",
      "buyer_given_name" => "Anna",
      "buyer_surname" => "Nowak"
    }

    review = review(:invoice, %{"invoice" => sale(buyer, "100")}, scope)

    # KSeF is not connected.
    refute Issuance.confirmable?(review)
    assert Issuance.confirmable_outside_ksef?(review)
    assert card(review) =~ "Anna Nowak kupuje na własny użytek"

    issued = Issuance.confirm(review, scope, outside_ksef?: true)
    assert %{phase: :outside_ksef, invoice: %{ksef_exemption: :consumer}} = issued
    assert card(issued) =~ "Wystawiona poza KSeF"

    # The same card confirmed again issues no second invoice.
    assert %{issued_id: id} = Issuance.confirm(review, scope, outside_ksef?: true)
    assert id == issued.issued_id

    correction =
      review(:correction, %{"original_invoice_id" => id, "invoice" => sale(buyer, "80")}, scope)

    assert %{phase: :outside_ksef} = Issuance.confirm(correction, scope, outside_ksef?: true)
  end

  test "the assistant's card offers a company's invoice only in KSeF", %{scope: scope} do
    buyer = %{
      "buyer_type" => "company",
      "buyer_full_name" => "Acme Sp. z o.o.",
      "buyer_id" => "5261040828"
    }

    review = review(:invoice, %{"invoice" => sale(buyer, "100")}, scope)

    refute Issuance.confirmable_outside_ksef?(review)
    refute card(review) =~ "poza KSeF"

    assert %{phase: :review, errors: [_required]} =
             Issuance.confirm(review, scope, outside_ksef?: true)
  end

  test "the assistant's card issues a pro forma once, without KSeF", %{scope: scope} do
    buyer = %{
      "buyer_type" => "company",
      "buyer_full_name" => "Acme Sp. z o.o.",
      "buyer_id" => "5261040828"
    }

    pro_forma = buyer |> sale("100") |> Map.delete("sale_date")
    review = review(:pro_forma, %{"pro_forma" => pro_forma}, scope)

    assert Issuance.confirmable?(review)
    refute Issuance.confirmable_outside_ksef?(review)
    refute card(review) =~ "Potwierdź i wyślij do KSeF"
    assert Firmowid.Invoicing.list_pro_formas!(scope: scope) == []

    review = Issuance.select_number(review, "PF/5/2026", scope)
    review = Issuance.update_notes(review, "Thank you", "Agreed by phone")
    issued = Issuance.confirm(review, scope)
    assert %{phase: :pro_forma, invoice: %{invoice_number: "PF/5/2026"}} = issued
    assert card(issued) =~ ~s(href="/pro-forma/#{issued.issued_id}")

    # The same card confirmed or opened again shows the issued pro forma instead of issuing another.
    assert %{phase: :pro_forma} = Issuance.confirm(review, scope)
    assert %{phase: :pro_forma} = Issuance.load(review, scope)

    assert [%{invoice_note: "Thank you", internal_note: "Agreed by phone"}] =
             Firmowid.Invoicing.list_pro_formas!(scope: scope)

    # Refreshed by someone who may no longer read it, the card still shows it.
    employee = scope.tenant |> user_in_org_fixture(%{role: :employee}) |> Scope.new!(scope.tenant)
    unread = Issuance.refresh(issued, employee)
    assert %{phase: :pro_forma, errors: [_unread]} = unread
    assert card(unread) =~ ~s(href="/pro-forma/#{issued.issued_id}")

    # Another card with a number taken meanwhile is refused.
    taken =
      :pro_forma
      |> review(%{"pro_forma" => pro_forma}, scope)
      |> Issuance.select_number("PF/5/2026", scope)

    assert %{phase: :review, errors: [_taken]} = Issuance.confirm(taken, scope)
  end

  defp review(kind, input, scope) do
    kind
    |> Issuance.new(%{"input" => input}, Ash.UUIDv7.generate(), %{})
    |> Issuance.load(scope)
  end

  defp card(issuance), do: render_component(&Card.card/1, id: "call", issuance: issuance, open?: false, dismissed?: false)

  defp sale(buyer, price) do
    today = Date.to_iso8601(LocalDate.today())

    Map.merge(buyer, %{
      "buyer_address" => "ul. Polna 1, 00-001 Warszawa",
      "sale_date" => today,
      "due_date" => today,
      "payment_method" => "cash",
      "sales_invoice_items" => [
        %{
          "name" => "Mug",
          "quantity" => "1",
          "unit" => "szt.",
          "unit_price" => price,
          "vat_rate" => "23"
        }
      ]
    })
  end
end
