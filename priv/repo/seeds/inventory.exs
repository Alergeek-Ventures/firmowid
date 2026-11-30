defmodule Firmowid.Seeds.Inventory do
  @moduledoc """
  Seeds example equipment: most pieces held by employees, one returned,
  several never issued and a few liquidated after their history.
  """

  alias Firmowid.Inventory.Equipment
  alias Firmowid.Inventory.EquipmentAssignment
  alias Firmowid.Seeds.Helpers

  def seed!(%{users: %{sable: sable, maren: maren} = users, bytecraft: bytecraft}) do
    today = Helpers.today()

    macbook = seed_equipment!(bytecraft.id, "MacBook Pro 14", :laptop, "C02XY1234ABC")
    thinkpad = seed_equipment!(bytecraft.id, "Lenovo ThinkPad T14", :laptop, "PF3ABC12")
    phone = seed_equipment!(bytecraft.id, "iPhone 15", :phone, "F2LXK0001")
    seed_equipment!(bytecraft.id, "Dell U2723QE", :monitor, nil)

    seed_assignment!(bytecraft.id, macbook, sable, Date.add(today, -60), %{
      issue_note: "Z ładowarką i etui"
    })

    seed_assignment!(bytecraft.id, thinkpad, maren, Date.add(today, -30), %{
      issue_note: "Rysa na klapie"
    })

    seed_assignment!(bytecraft.id, phone, maren, Date.add(today, -120), %{
      issue_note: "Nowy, w pudełku",
      returned_on: Date.add(today, -35),
      return_note: "Kompletny, bez uszkodzeń"
    })

    for {name, kind, serial_number, holder, days_ago, issue_note} <- developer_equipment() do
      equipment = seed_equipment!(bytecraft.id, name, kind, serial_number)

      if holder do
        seed_assignment!(bytecraft.id, equipment, users[holder], Date.add(today, -days_ago), %{
          issue_note: issue_note
        })
      end
    end

    for {name, kind, serial_number, added_days_ago, history, liquidated_days_ago, reason} <-
          liquidated_equipment() do
      # Added long ago, so the history and the liquidation follow it.
      added_at = DateTime.shift(DateTime.utc_now(:second), day: -added_days_ago)

      equipment =
        seed_equipment!(bytecraft.id, name, kind, serial_number, %{
          inserted_at: added_at,
          updated_at: added_at,
          liquidated_on: Date.add(today, -liquidated_days_ago),
          liquidation_note: reason
        })

      with {holder, issued_days_ago, returned_days_ago, return_note} <- history do
        seed_assignment!(
          bytecraft.id,
          equipment,
          users[holder],
          Date.add(today, -issued_days_ago),
          %{
            returned_on: Date.add(today, -returned_days_ago),
            return_note: return_note
          }
        )
      end
    end
  end

  # Name, kind, serial number, holder (nil when never issued), days since the issue, issue note.
  defp developer_equipment do
    [
      {"MacBook Air 13 M3", :laptop, "C02ZM3AIR13", :jules, 210, "Z ładowarką USB-C"},
      {"Dell XPS 15", :laptop, "DXPS15-7Q2K", :maren, 95, nil},
      {"LG UltraFine 27UN880", :monitor, "LG27UN880-0042", :sable, 180, "Z ramieniem Ergo"},
      {"Samsung Odyssey G7 32\"", :monitor, "SG7-32-91KQ", nil, nil, nil},
      {"Keychron K2 Pro", :other, "KK2P-11873", :tomek, 60, nil},
      {"Logitech MX Master 3S", :other, "LMX3S-55120", :kira, 40, nil},
      {"Słuchawki Sony WH-1000XM5", :other, "SONYXM5-3381", :jules, 25, "Z etui"},
      {"Google Pixel 8", :phone, "PX8-TEST-07", :maren, 14, "Do testów aplikacji mobilnej"},
      {"Stacja dokująca CalDigit TS4", :other, "CDTS4-2290", nil, nil, nil},
      {"Raspberry Pi 5 (8 GB)", :other, nil, nil, nil, nil},
      {"Lenovo ThinkPad X1 Carbon", :laptop, "PW0X1C-5521", :kira, 150, "Z torbą na laptopa"},
      {"Apple iPad Air 11", :other, "DMPXQ1PAD11", :sable, 45, "Z rysikiem"},
      {"Dell P2423D", :monitor, "CN-0P2423-7781", :tomek, 120, nil},
      {"Samsung Galaxy S24", :phone, "R5CX10AB77", :kira, 70, "Telefon służbowy z kartą SIM"},
      {"Logitech Brio 4K", :other, "LBRIO-20931", :maren, 33, nil},
      {"Jabra Evolve2 65", :other, "JE265-44810", :tomek, 10, "Z adapterem USB"},
      {"HP EliteBook 840 G10", :laptop, "5CG3341XYZ", nil, nil, nil},
      {"BenQ PD2705U", :monitor, "BQPD27-6610", nil, nil, nil},
      {"iPhone 14", :phone, "F2LXK0014", nil, nil, nil},
      {"Apple Magic Keyboard", :other, "MKB-PL-3302", nil, nil, nil}
    ]
  end

  # Name, kind, serial number, days since it was added, its returned assignment
  # ({holder, days since the issue, days since the return, return note}, or nil when
  # never issued), days since the liquidation and its reason.
  defp liquidated_equipment do
    [
      {"MacBook Pro 13 (2019)", :laptop, "C02YT2019MBP", 900, {:sable, 880, 40, "Bateria puchnie, nie trzyma ładowania"},
       30, "Spuchnięta bateria, naprawa nieopłacalna"},
      {"iPhone 11", :phone, "F2LXK0011", 1000, {:maren, 990, 200, "Pęknięty ekran"}, 190,
       "Pęknięty ekran i uszkodzona płyta główna po upadku"},
      {"Dell U2419H", :monitor, "CN-0U2419-1203", 1200, nil, 120, "Martwe piksele i migające podświetlenie"},
      {"Lenovo ThinkPad T480", :laptop, "PF1T480X", 1300, {:tomek, 1290, 400, nil}, 380,
       "Sprzedany pracownikowi po zakończeniu amortyzacji"},
      {"Logitech MX Keys", :other, "LMXK-77120", 500, {:jules, 480, 90, "Zgłoszono zgubienie"}, 90,
       "Zgubiona podczas podróży służbowej"}
    ]
  end

  defp seed_equipment!(organization_id, name, kind, serial_number, attributes \\ %{}) do
    Ash.Seed.seed!(
      Equipment,
      Map.merge(
        %{organization_id: organization_id, name: name, kind: kind, serial_number: serial_number},
        attributes
      )
    )
  end

  defp seed_assignment!(organization_id, equipment, user, issued_on, attributes) do
    Ash.Seed.seed!(
      EquipmentAssignment,
      Map.merge(
        %{
          organization_id: organization_id,
          equipment_id: equipment.id,
          member_id: user.member.id,
          issued_on: issued_on
        },
        attributes
      )
    )
  end
end
