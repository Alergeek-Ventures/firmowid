defmodule Firmowid.Seeds.Inventory do
  @moduledoc "Seeds example equipment: most pieces held by employees, one returned and several never issued."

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
      {"Raspberry Pi 5 (8 GB)", :other, nil, nil, nil, nil}
    ]
  end

  defp seed_equipment!(organization_id, name, kind, serial_number) do
    Ash.Seed.seed!(Equipment, %{
      organization_id: organization_id,
      name: name,
      kind: kind,
      serial_number: serial_number
    })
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
