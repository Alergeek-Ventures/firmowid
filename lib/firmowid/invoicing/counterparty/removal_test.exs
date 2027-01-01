defmodule Firmowid.Invoicing.Counterparty.RemovalTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Analysis
  alias Firmowid.Analysis.CounterpartyCategory
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.LocalDate
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.Timetracker.Project

  @nip "5261040828"

  setup do
    user = admin_fixture()

    user.member.organization_id
    |> Firmowid.Core.get_organization!(actor: user, tenant: user.member.organization_id)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    %{scope: %Scope{actor: user, tenant: user.member.organization_id}}
  end

  describe "merge" do
    test "moves everything that names the duplicate and leaves the documents as they were", %{
      scope: scope
    } do
      kept = company!(scope, %{full_name: "Acme", email: "biuro@example.com"})

      duplicate =
        company!(scope, %{
          full_name: "Acme Sp. z o.o.",
          tax_id: @nip,
          email: "inny@example.com",
          phone: "123"
        })

      records = [
        sales_invoice!(scope, duplicate, "Acme Sp. z o.o."),
        cost_invoice!(scope, duplicate, "Acme Sp. z o.o."),
        pro_forma!(scope, %{counterparty_id: duplicate.id}),
        invoice_third_party!(scope, duplicate),
        seed!(scope, Project, %{name: "Strona", counterparty_id: duplicate.id})
      ]

      named_inside = pro_forma!(scope, %{third_parties: [third_party(duplicate)]})

      wizard =
        seed!(scope, WizardState, %{
          counterparty_id: duplicate.id,
          third_parties: [third_party(duplicate)]
        })

      assert {:ok, merged} = Invoicing.merge_counterparty(kept, duplicate.id, scope: scope)

      # The number moves with the card that had it; what the other one had stays.
      assert %{
               normalized_tax_id: @nip,
               full_name: "Acme",
               email: "biuro@example.com",
               phone: "123"
             } = merged

      for record <- records do
        assert fields(reload(record)) == record |> fields() |> Map.put(:counterparty_id, kept.id)
      end

      assert [%{counterparty_id: party_id}] = reload(named_inside).third_parties
      assert party_id == kept.id

      assert %{counterparty_id: buyer_id, third_parties: [%{counterparty_id: ^party_id}]} =
               reload(wizard)

      assert buyer_id == kept.id

      old = reload(duplicate)
      assert %{tax_id: nil, normalized_tax_id: nil} = old
      assert old.merged_into_id == kept.id
      assert old.archived_at
      assert [%{id: only_id}] = Invoicing.list_counterparties!(%{status: :active}, scope: scope)
      assert only_id == kept.id

      # Also from a page that read it before the merge.
      for card <- [old, duplicate] do
        assert {:error, _merged} = Invoicing.archive_counterparty(card, scope: scope)
        assert {:error, _merged} = Invoicing.unarchive_counterparty(card, scope: scope)
        assert {:error, _merged} = Invoicing.destroy_counterparty(card, scope: scope)

        assert {:error, _merged} =
                 Invoicing.update_counterparty(card, %{phone: "456"}, scope: scope)
      end

      # Forms opened before the merge still send the duplicate.
      assert {:ok, draft} =
               Invoicing.draft_sales_invoice(%{input: draft_input(duplicate)}, scope: scope)

      assert %{counterparty_id: ^buyer_id, third_parties: [%{counterparty_id: ^buyer_id}]} =
               Ash.load!(draft, :third_parties, scope: scope)

      assert {:ok, %{counterparty_id: ^buyer_id}} =
               Project.create(%{name: "Nowy", counterparty_id: duplicate.id}, scope: scope)
    end

    test "keeps each third-party relation once and none of the counterparty with itself", %{
      scope: scope
    } do
      kept = company!(scope, %{full_name: "Acme"})
      duplicate = company!(scope, %{full_name: "Acme Sp. z o.o."})
      branch = company!(scope, %{full_name: "Oddział"})
      owner = company!(scope, %{full_name: "Gmina"})

      for {buyer, party, default?} <- [
            {kept, branch, false},
            {duplicate, branch, true},
            {owner, duplicate, false},
            {kept, duplicate, false}
          ] do
        seed!(scope, CounterpartyThirdParty, %{
          buyer_id: buyer.id,
          party_id: party.id,
          role: :recipient,
          is_default: default?
        })
      end

      Invoicing.merge_counterparty!(kept, duplicate.id, scope: scope)

      assert Enum.sort([{kept.id, branch.id, true}, {owner.id, kept.id, false}]) ==
               [scope: scope]
               |> CounterpartyThirdParty.list!()
               |> Enum.map(&{&1.buyer_id, &1.party_id, &1.is_default})
               |> Enum.sort()
    end

    test "the analysis shows one counterparty under the category confirmed for either", %{
      scope: scope
    } do
      kept = company!(scope, %{full_name: "Acme"})
      duplicate = company!(scope, %{full_name: "Studio Acme"})
      cost_invoice!(scope, kept, "Acme")
      cost_invoice!(scope, duplicate, "Studio Acme")
      confirm!(scope, "Studio Acme", :services)

      assert [_kept, _duplicate] = expense_entries(scope)
      Invoicing.merge_counterparty!(kept, duplicate.id, scope: scope)

      assert [%{count: 2, names: names, category: :services}] = expense_entries(scope)
      assert Enum.sort(names) == ["Acme", "Studio Acme"]

      assert [%{category: :services}, %{category: :services}] =
               CounterpartyCategory.list!(scope: scope)
    end

    test "is refused for two clients and changes nothing", %{scope: scope} do
      kept = company!(scope, %{full_name: "Acme", tax_id: @nip})
      other = company!(scope, %{full_name: "Acme", tax_id: "1234563218"})

      person =
        seed!(scope, Counterparty, %{
          type: :individual,
          given_name: "Jan",
          surname: "Kowalski",
          country: "PL"
        })

      archived =
        scope |> company!(%{full_name: "Acme"}) |> Invoicing.archive_counterparty!(scope: scope)

      invoice = sales_invoice!(scope, other, "Acme")

      for id <- [other.id, person.id, archived.id, kept.id, Ash.UUIDv7.generate()] do
        assert {:error, %Invalid{}} =
                 Invoicing.merge_counterparty(kept, id, scope: scope)
      end

      assert reload(invoice).counterparty_id == other.id
      assert %{archived_at: nil, merged_into_id: nil} = reload(other)
    end

    test "is refused for a counterparty of another organization and for who cannot archive", %{
      scope: scope
    } do
      stranger = admin_fixture()

      foreign =
        company!(%Scope{actor: stranger, tenant: stranger.member.organization_id}, %{
          full_name: "Acme"
        })

      kept = company!(scope, %{full_name: "Acme"})
      duplicate = company!(scope, %{full_name: "Acme"})

      assert {:error, %Invalid{}} =
               Invoicing.merge_counterparty(kept, foreign.id, scope: scope)

      seller = %{scope | actor: user_in_org_fixture(scope.tenant, %{role: :sales_invoicing})}

      assert {:error, %Forbidden{}} =
               Invoicing.merge_counterparty(kept, duplicate.id, scope: seller)

      assert {:error, %Forbidden{}} = Invoicing.destroy_counterparty(kept, scope: seller)
    end
  end

  describe "delete" do
    test "is refused while anything but an unfinished invoice names the counterparty", %{
      scope: scope
    } do
      other = company!(scope, %{full_name: "Gmina"})

      for use <- [
            &sales_invoice!(scope, &1, "Acme"),
            &cost_invoice!(scope, &1, "Acme"),
            &pro_forma!(scope, %{counterparty_id: &1.id}),
            &pro_forma!(scope, %{third_parties: [third_party(&1)]}),
            &recurring_invoice!(scope, %{counterparty_id: &1.id}),
            &recurring_invoice!(scope, %{third_parties: [third_party(&1)]}),
            &invoice_third_party!(scope, &1),
            &seed!(scope, CounterpartyThirdParty, %{
              buyer_id: &1.id,
              party_id: other.id,
              role: :recipient
            }),
            &seed!(scope, CounterpartyThirdParty, %{
              buyer_id: other.id,
              party_id: &1.id,
              role: :recipient
            }),
            &company!(scope, %{full_name: "Acme Sp. z o.o.", merged_into_id: &1.id}),
            &seed!(scope, Project, %{name: "Projekt #{&1.id}", counterparty_id: &1.id})
          ] do
        counterparty = company!(scope, %{full_name: "Acme"})
        use.(counterparty)

        assert {:error, %Invalid{}} =
                 Invoicing.destroy_counterparty(counterparty, scope: scope)

        assert reload(counterparty)
      end
    end

    test "removes an unused one and frees the unfinished invoice that chose it", %{scope: scope} do
      counterparty = company!(scope, %{full_name: "Acme"})

      wizard =
        seed!(scope, WizardState, %{
          counterparty_id: counterparty.id,
          third_parties: [third_party(counterparty)]
        })

      assert :ok = Invoicing.destroy_counterparty(counterparty, scope: scope)
      assert [] = Invoicing.list_counterparties!(%{status: :all}, scope: scope)

      assert %{counterparty_id: nil, third_parties: [%{counterparty_id: nil, full_name: "Acme"}]} =
               reload(wizard)
    end
  end

  test "an unfinished invoice takes only a counterparty of its organization", %{scope: scope} do
    other = admin_fixture()

    foreign =
      company!(%Scope{actor: other, tenant: other.member.organization_id}, %{full_name: "Acme"})

    own = company!(scope, %{full_name: "Acme"})
    wizard = seed!(scope, WizardState, %{})

    for write <- [&WizardState.update_counterparty/3, &WizardState.populate_from_invoice/3] do
      assert {:error, %Invalid{errors: [%{field: :counterparty_id}]}} =
               write.(wizard, buyer(foreign), scope: scope)

      assert {:ok, %{counterparty_id: counterparty_id}} = write.(wizard, buyer(own), scope: scope)
      assert counterparty_id == own.id
    end

    Repo.query!("DELETE FROM counterparties WHERE id = $1", [Ecto.UUID.dump!(own.id)])
    assert %{counterparty_id: nil} = reload(wizard)
  end

  defp buyer(counterparty) do
    %{
      counterparty_id: counterparty.id,
      buyer_type: :company,
      buyer_full_name: "Acme",
      buyer_country: "PL",
      buyer_id: @nip,
      buyer_address: "ul. Testowa 1, 00-001 Warszawa"
    }
  end

  test "suggests as duplicates the same or similar names where one has no number", %{scope: scope} do
    for attrs <- [
          %{full_name: "Acme Sp. z o.o.", tax_id: @nip},
          %{full_name: "ACME sp. z o.o."},
          %{full_name: "Szkoła Podstawowa nr 5"},
          %{full_name: "Szkoła Podstawowa nr 6"},
          %{full_name: "Piekarnia Kowalski"},
          %{full_name: "Piekarnia Kowalsky"},
          %{full_name: "Beta Sp. z o.o.", tax_id: "1234563218"},
          %{full_name: "Beta Sp. z o.o.", tax_id: "1111111111"}
        ],
        do: company!(scope, attrs)

    pairs =
      %{status: :active}
      |> Invoicing.list_counterparties!(load: [:display_label], scope: scope)
      |> CounterpartyDetection.duplicate_pairs()
      |> Enum.map(fn {one, other} -> Enum.sort([one.full_name, other.full_name]) end)
      |> Enum.sort()

    assert pairs == [
             ["ACME sp. z o.o.", "Acme Sp. z o.o."],
             ["Piekarnia Kowalski", "Piekarnia Kowalsky"]
           ]
  end

  # Seeded, because the form no longer saves a Polish company without a number.
  defp company!(scope, attrs) do
    seed!(
      scope,
      Counterparty,
      Map.merge(%{country: "PL", normalized_tax_id: attrs[:tax_id]}, attrs)
    )
  end

  defp seed!(scope, resource, attrs), do: resource |> Ash.Seed.seed!(attrs, tenant: scope.tenant) |> reload()

  defp reload(%resource{} = record) do
    Repo.get!(resource, record.id)
  end

  defp draft_input(counterparty) do
    %{
      counterparty_id: counterparty.id,
      sale_date: LocalDate.today(),
      due_date: LocalDate.today(),
      payment_method: :transfer,
      currency: "PLN",
      seller_account_number: "11 1111 1111 1111 1111 1111 1111",
      buyer_type: :company,
      buyer_id: "1234563218",
      buyer_full_name: "Acme",
      buyer_address: "Prosta 1, 00-001 Warszawa",
      buyer_country: "PL",
      sales_invoice_items: [
        %{
          index: 0,
          name: "Usługa",
          quantity: 1,
          unit: "szt.",
          unit_price: Decimal.new("100.00"),
          vat_rate: "23"
        }
      ],
      third_parties: [
        Map.merge(third_party(counterparty), %{
          country: "PL",
          address: "Prosta 1, 00-001 Warszawa"
        })
      ]
    }
  end

  # Everything the row keeps, so that a changed document is seen.
  defp fields(%resource{} = record),
    do: Map.take(record, resource |> Ash.Resource.Info.attributes() |> Enum.map(& &1.name))

  defp sales_invoice!(scope, counterparty, buyer) do
    invoice =
      seed_sales_invoice!(
        %{
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          counterparty_id: counterparty && counterparty.id,
          buyer_full_name: buyer,
          buyer_type: :company,
          buyer_country: "PL",
          seller_display_name: "Nasza Firma",
          sale_date: ~D[2026-10-01],
          issue_date: ~D[2026-10-01],
          due_date: ~D[2026-10-15],
          payment_method: :transfer,
          currency: "PLN"
        },
        scope: scope
      )

    reload(%SalesInvoice{id: invoice.id, organization_id: scope.tenant})
  end

  defp cost_invoice!(scope, counterparty, seller) do
    seed!(scope, CostInvoice, %{
      counterparty_id: counterparty.id,
      seller: seller,
      seller_display_name: seller,
      sale_date: LocalDate.today(),
      issue_date: LocalDate.today(),
      # Paid outside the bank, so the analysis counts it without a transfer.
      skip_invoicing: true,
      amount: Money.new!(:PLN, "-100.00"),
      invoice_identifier: "FV/#{System.unique_integer([:positive])}"
    })
  end

  defp pro_forma!(scope, attrs) do
    seed!(
      scope,
      ProFormaInvoice,
      Map.merge(
        %{
          number: "PF/#{System.unique_integer([:positive])}",
          invoice_type: :poland,
          issue_date: ~D[2026-10-01],
          due_date: ~D[2026-10-15],
          payment_method: :transfer,
          currency: "PLN",
          amount: Money.new!(:PLN, "123.00"),
          buyer_type: :company,
          items: []
        },
        attrs
      )
    )
  end

  defp recurring_invoice!(scope, attrs) do
    seed!(
      scope,
      RecurringInvoice,
      Map.merge(
        %{
          rhythm: :yearly,
          issue_day: 1,
          issue_date: ~D[2026-10-01],
          payment_days: 14,
          invoice_type: :poland,
          payment_method: :transfer,
          currency: "PLN",
          amount: Money.new!(:PLN, "123.00"),
          buyer_type: :company,
          items: []
        },
        attrs
      )
    )
  end

  defp invoice_third_party!(scope, counterparty) do
    seed!(scope, SalesInvoiceThirdParty, %{
      sales_invoice_id: sales_invoice!(scope, nil, "Kupujący").id,
      counterparty_id: counterparty.id,
      index: 0,
      role: :recipient,
      type: :company,
      full_name: counterparty.full_name
    })
  end

  defp third_party(counterparty),
    do: %{counterparty_id: counterparty.id, role: :recipient, type: :company, full_name: counterparty.full_name}

  defp confirm!(scope, name, category) do
    :ok =
      CounterpartyCategory.confirm_counterparties!(
        [%{side: :expenses, counterparty_name: name, category: category}],
        scope: scope
      )
  end

  defp expense_entries(scope), do: Analysis.get_category_review(LocalDate.today().year, scope).groups
end
