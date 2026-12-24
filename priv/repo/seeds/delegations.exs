defmodule Firmowid.Seeds.Delegations do
  @moduledoc "Seeds example business-trip delegations for Kinga Nowak, with unmatched transfers that pay one."

  alias Firmowid.Delegations.Delegation
  alias Firmowid.Delegations.DelegationExpense
  alias Firmowid.Delegations.Settlement
  alias Firmowid.Scope
  alias Firmowid.Seeds.Helpers

  @seed_actor %Firmowid.Core.User{
    id: "00000000-0000-0000-0000-000000000000",
    member: %Firmowid.Core.Member{role: :admin}
  }
  @timezone "Europe/Warsaw"

  def seed!(%{users: %{kira: kira}, bytecraft: bytecraft, bank_accounts: %{pln: bank}}) do
    monday = next_monday()
    thursday = Date.add(monday, 3)
    friday = Date.add(monday, 4)
    sunday = Date.add(monday, 6)

    train =
      seed_delegation!(
        "Delegacja Wrocław - Kraków",
        "Kraków",
        [:railway],
        "Spotkanie projektowe w Krakowie",
        monday,
        thursday,
        "1200.00",
        kira.member.id,
        bytecraft.id,
        :in_progress
      )

    seed_expense!(train, bytecraft.id, :transport, "bilet-pkp-wroclaw-krakow.pdf", "110.00", %{
      type: "transport",
      transport_type: :railway,
      trips: [trip(monday, ~T[07:30:00], "Wrocław Główny", monday, ~T[11:00:00], "Kraków Główny")]
    })

    seed_expense!(train, bytecraft.id, :transport, "bilet-pkp-krakow-wroclaw.pdf", "110.00", %{
      type: "transport",
      transport_type: :railway,
      trips: [
        trip(thursday, ~T[18:30:00], "Kraków Główny", thursday, ~T[22:00:00], "Wrocław Główny")
      ]
    })

    seed_expense!(train, bytecraft.id, :accommodation, "nocleg-studencka.pdf", "900.00", %{
      type: "accommodation",
      locality: "Studencka 12, Kraków",
      arrival_date: monday,
      departure_date: thursday,
      description: "Nocleg na 3 noce przy ul. Studenckiej"
    })

    flight =
      seed_delegation!(
        "Delegacja Kraków - Londyn",
        "Londyn",
        [:airplane],
        "Warsztaty z zespołem w Londynie",
        friday,
        sunday,
        "3000.00",
        kira.member.id,
        bytecraft.id,
        :awaiting_signature,
        %{
          destination_country: "GB",
          per_diem_nbp_rate: Decimal.new("5.2143"),
          per_diem_nbp_rate_date: Date.add(friday, -10),
          trip_started_at: NaiveDateTime.new!(friday, ~T[06:30:00]),
          abroad_started_at: NaiveDateTime.new!(friday, ~T[08:00:00]),
          abroad_ended_at: NaiveDateTime.new!(sunday, ~T[23:20:00]),
          trip_ended_at: NaiveDateTime.new!(Date.add(sunday, 1), ~T[00:30:00]),
          provided_breakfasts: 2,
          local_transport_lump_sum: true,
          station_transfers: 2
        }
      )

    seed_expense!(flight, bytecraft.id, :transport, "bilet-lotniczy-londyn.pdf", "1250.00", %{
      type: "transport",
      transport_type: :airplane,
      trips: [
        trip(friday, ~T[08:00:00], "Kraków Airport", friday, ~T[09:30:00], "London Heathrow"),
        trip(sunday, ~T[20:00:00], "London Heathrow", sunday, ~T[23:20:00], "Kraków Airport")
      ]
    })

    seed_expense!(flight, bytecraft.id, :accommodation, "nocleg-londyn.pdf", "1400.00", %{
      type: "accommodation",
      locality: "18 Borough High Street, London",
      arrival_date: friday,
      departure_date: sunday,
      description: "Nocleg na 2 noce w Londynie"
    })

    seed_expense!(flight, bytecraft.id, :other, "transfer-londyn.pdf", "85.00", %{
      type: "other",
      description: "Transfer lotnisko - hotel"
    })

    submitted =
      seed_delegation!(
        "Delegacja Wrocław - Warszawa",
        "Warszawa",
        [:railway],
        "Rozmowy z partnerem biznesowym",
        Date.add(monday, -14),
        Date.add(monday, -13),
        "700.00",
        kira.member.id,
        bytecraft.id,
        :submitted,
        %{
          trip_started_at: NaiveDateTime.new!(Date.add(monday, -14), ~T[06:15:00]),
          trip_ended_at: NaiveDateTime.new!(Date.add(monday, -13), ~T[21:40:00]),
          lump_sum_nights: 1,
          local_transport_lump_sum: true
        }
      )

    seed_expense!(submitted, bytecraft.id, :transport, "bilet-warszawa.pdf", "420.00", %{
      type: "transport",
      transport_type: :railway,
      trips: [
        trip(
          Date.add(monday, -14),
          ~T[07:00:00],
          "Wrocław Główny",
          Date.add(monday, -14),
          ~T[10:40:00],
          "Warszawa Centralna"
        )
      ]
    })

    seed_transfers!(submitted, kira, bytecraft, bank)
  end

  # One transfer per part of the trip: the advance and the settlement, here a return by the employee.
  defp seed_transfers!(delegation, user, organization, bank) do
    delegation = Ash.load!(delegation, :expenses, scope: Scope.new!(user, organization.id))
    company = %{name: organization.name, account: bank.iban}
    employee = %{name: user.member.name, account: nil}

    for payment <- Settlement.payments(delegation) do
      {debtor, creditor, amount} =
        case payment.direction do
          :expense -> {company, employee, Money.negate!(payment.amount)}
          :income -> {employee, company, payment.amount}
        end

      {title, date} =
        case payment.kind do
          :advance -> {"zaliczka", Date.add(delegation.start_date, -3)}
          :settlement -> {"rozliczenie", Helpers.today()}
        end

      Helpers.seed_transaction!(
        %{
          internal_transaction_id: "delegacja_#{payment.kind}",
          debtor_name: debtor.name,
          debtor_account: debtor.account,
          creditor_name: creditor.name,
          creditor_account: creditor.account,
          amount: amount,
          booking_date: date,
          value_date: date,
          remittance_information_unstructured: "#{delegation.title}, #{title}",
          bank_account_id: bank.id
        },
        organization.id
      )
    end
  end

  defp seed_delegation!(
         title,
         destination,
         transport_types,
         purpose,
         start_date,
         end_date,
         expected_cost,
         member_id,
         organization_id,
         status,
         attributes \\ %{}
       ) do
    reference =
      "DEMO-#{String.slice(member_id, 0, 8)}-#{Calendar.strftime(Date.beginning_of_month(start_date), "%Y-%m")}-#{start_date.day}"

    settlement_metadata =
      case status do
        :awaiting_signature ->
          %{
            settlement_sequence: 1,
            settlement_year: Helpers.today().year,
            settlement_prepared_at: DateTime.utc_now()
          }

        :submitted ->
          signed_settlement_blob =
            Helpers.seed_blob!(
              %{
                blob_path: "delegations/#{reference}/podpisane-rozliczenie.pdf",
                blob_checksum: Base.encode16(:crypto.hash(:sha256, "settlement-#{reference}"), case: :lower),
                original_filename: "podpisane-rozliczenie.pdf"
              },
              organization_id
            )

          %{
            settlement_sequence: 2,
            settlement_year: Helpers.today().year,
            settlement_prepared_at: DateTime.utc_now(),
            submitted_at: DateTime.utc_now(),
            signed_settlement_blob_id: signed_settlement_blob.id
          }

        :in_progress ->
          %{}
      end

    Ash.Seed.seed!(
      Delegation,
      Map.merge(
        %{
          title: title,
          destination: destination,
          transport_types: transport_types,
          purpose: purpose,
          billing_month: Date.beginning_of_month(start_date),
          start_date: start_date,
          end_date: end_date,
          expected_cost: Helpers.money!(:PLN, expected_cost),
          advance_amount: Helpers.money!(:PLN, expected_cost),
          status: status,
          reference: reference,
          member_id: member_id,
          organization_id: organization_id
        },
        Map.merge(settlement_metadata, attributes)
      ),
      tenant: organization_id
    )
  end

  defp seed_expense!(delegation, organization_id, kind, filename, amount, details) do
    Ash.Seed.seed!(
      DelegationExpense,
      %{
        delegation_id: delegation.id,
        organization_id: organization_id,
        kind: kind,
        original_filename: filename,
        document_number: "DEMO-#{delegation.id}",
        expense_amount: Helpers.money!(:PLN, amount),
        details: details
      },
      tenant: organization_id
    )
  end

  defp trip(departure_date, departure_time, departure_city, arrival_date, arrival_time, arrival_city),
    do: %{
      departure_city: departure_city,
      departure_local_datetime: NaiveDateTime.new!(departure_date, departure_time),
      departure_datetime: DateTime.new!(departure_date, departure_time, @timezone),
      arrival_city: arrival_city,
      arrival_local_datetime: NaiveDateTime.new!(arrival_date, arrival_time),
      arrival_datetime: DateTime.new!(arrival_date, arrival_time, @timezone)
    }

  defp next_monday, do: then(Helpers.today(), &Date.add(&1, rem(8 - Date.day_of_week(&1), 7)))
end
