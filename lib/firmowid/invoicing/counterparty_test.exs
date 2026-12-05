defmodule Firmowid.Invoicing.CounterpartyTest do
  @moduledoc false
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures

  alias Ash.Error.Forbidden
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Scope

  @nip "1111111111"

  setup do
    user = admin_fixture()

    %{
      scope: %Scope{actor: user, tenant: user.member.organization_id},
      organization_id: user.member.organization_id
    }
  end

  describe "linking invoices" do
    test "a new counterparty takes the unlinked invoices that carry its NIP", %{
      scope: scope,
      organization_id: org_id
    } do
      sales = seed_sales_invoice!(org_id, %{buyer_id: "PL 111-111-11-11"})
      draft = seed_sales_invoice!(org_id, %{buyer_id: @nip, invoice_number: nil})
      cost = seed_cost_invoice!(org_id, %{seller_nip: "PL" <> @nip, seller_country_code: nil})
      foreign_cost = seed_cost_invoice!(org_id, %{seller_nip: @nip, seller_country_code: "DE"})

      {:ok, other} = create_counterparty(scope, "1234563218")
      taken = seed_sales_invoice!(org_id, %{buyer_id: @nip, counterparty_id: other.id})

      {:ok, counterparty} = create_counterparty(scope, @nip)

      assert counterparty_id(SalesInvoice, sales, scope) == counterparty.id
      assert counterparty_id(SalesInvoice, draft, scope) == counterparty.id
      assert counterparty_id(CostInvoice, cost, scope) == counterparty.id
      assert counterparty_id(CostInvoice, foreign_cost, scope) == nil
      assert counterparty_id(SalesInvoice, taken, scope) == other.id
    end

    test "a new cost invoice is linked to the counterparty with the seller's NIP", %{scope: scope} do
      {:ok, counterparty} = create_counterparty(scope, @nip)

      {:ok, invoice} =
        CostInvoice.create_from_ksef(cost_invoice_attrs(%{seller_nip: "111-111-11-11"}),
          scope: scope
        )

      assert invoice.counterparty_id == counterparty.id
    end
  end

  describe "someone who only issues sales invoices" do
    test "saves a counterparty that takes unreadable cost invoices, but cannot archive it", %{
      scope: admin_scope,
      organization_id: org_id
    } do
      user = user_in_org_fixture(org_id, %{role: :sales_invoicing})
      scope = %Scope{actor: user, tenant: org_id}
      cost = seed_cost_invoice!(org_id, %{seller_nip: @nip})

      assert {:ok, counterparty} = create_counterparty(scope, @nip)

      assert {:ok, _counterparty} =
               Invoicing.update_counterparty(counterparty, %{phone: "+48 600 100 200"}, scope: scope)

      assert [_counterparty] = Invoicing.list_counterparties!(%{}, scope: scope)
      assert {:error, %Forbidden{}} = Invoicing.archive_counterparty(counterparty, scope: scope)

      # The value counts the payments matched to invoices, which this role does not see.
      paid = seed_sales_invoice!(org_id, %{buyer_id: @nip, counterparty_id: counterparty.id})
      match_payment!(paid)

      assert %{cooperation_value: %{currency: "PLN"}} =
               Ash.load!(counterparty, :cooperation_value, scope: admin_scope)

      assert %{cooperation_value: %Ash.ForbiddenField{}} =
               Ash.load!(counterparty, :cooperation_value, scope: scope)

      assert counterparty_id(CostInvoice, cost, admin_scope) == counterparty.id
    end
  end

  describe "changing the tax ID" do
    test "is blocked once the counterparty has invoices", %{scope: scope, organization_id: org_id} do
      {:ok, counterparty} = create_counterparty(scope, @nip)
      seed_cost_invoice!(org_id, %{seller_nip: @nip, counterparty_id: counterparty.id})

      assert {:error, error} =
               Invoicing.update_counterparty(counterparty, %{tax_id: "1234563218"}, scope: scope)

      assert Exception.message(error) =~
               "cannot be changed because this counterparty already has invoices"

      assert {:ok, _same} =
               Invoicing.update_counterparty(counterparty, %{tax_id: "111-111-11-11"}, scope: scope)
    end

    test "is allowed while the counterparty has no invoices", %{scope: scope} do
      {:ok, counterparty} = create_counterparty(scope, @nip)

      assert {:ok, %{normalized_tax_id: "1234563218"}} =
               Invoicing.update_counterparty(counterparty, %{tax_id: "1234563218"}, scope: scope)
    end
  end

  defp create_counterparty(scope, nip) do
    Invoicing.create_counterparty(
      %{type: :company, country: "PL", tax_id: nip, full_name: "Acme #{nip} Sp. z o.o."},
      scope: scope
    )
  end

  defp counterparty_id(resource, record, scope), do: Ash.get!(resource, record.id, scope: scope).counterparty_id

  defp seed_sales_invoice!(organization_id, attrs) do
    Ash.Seed.seed!(
      SalesInvoice,
      Map.merge(
        %{
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          buyer_full_name: "Acme Sp. z o.o.",
          buyer_type: :company,
          buyer_country: "PL",
          seller_display_name: "Our Company",
          sale_date: ~D[2026-11-02],
          issue_date: ~D[2026-11-02],
          due_date: ~D[2026-11-16],
          payment_method: :transfer,
          currency: "PLN",
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  defp match_payment!(invoice) do
    expected =
      Ash.Seed.seed!(ExpectedTransaction, %{
        date: ~D[2026-11-10],
        amount: Money.new!("PLN", "123.00"),
        description: "Payment",
        organization_id: invoice.organization_id
      })

    Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
      sales_invoice_id: invoice.id,
      expected_transaction_id: expected.id,
      organization_id: invoice.organization_id
    })
  end

  defp seed_cost_invoice!(organization_id, attrs) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.put(cost_invoice_attrs(attrs), :organization_id, organization_id)
    )
  end

  defp cost_invoice_attrs(attrs) do
    Map.merge(
      %{
        seller: "Acme Sp. z o.o.",
        seller_display_name: "Acme",
        sale_date: ~D[2026-11-02],
        issue_date: ~D[2026-11-02],
        due_date: ~D[2026-11-16],
        items_list: [%{"name" => "Hosting", "quantity" => 1, "price" => 100}],
        amount: Money.new!("PLN", "-123.00"),
        invoice_identifier: "FV/#{System.unique_integer([:positive])}",
        ksef_number: "KSEF-TEST-#{System.unique_integer([:positive])}"
      },
      attrs
    )
  end
end
