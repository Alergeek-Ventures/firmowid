defmodule Firmowid.Invoicing.ThirdPartyRole do
  @moduledoc """
  The role of a third party on a sales invoice (FA(3) `Podmiot3`, `TRolaPodmiotu3`).

  Each role but `:other` has an FA(3) code; `:other` is written as `RolaInna` with a description
  (`OpisRoli`). Roles on the buyer's side are the ones an invoice issued in Firmowid offers. Those on
  the seller's side (`:original_entity`, `:issuer`, `:local_government_issuer`,
  `:vat_group_member_issuer`) and the factor come only from invoices imported from KSeF: Firmowid
  reads them, but does not issue invoices naming them.
  """
  use Gettext, backend: Firmowid.Gettext

  use Ash.Type.Enum,
    values: [
      factor: [
        label: gettext_noop("Factor"),
        description:
          "Factor (1): the receivables of the invoice were assigned to it. Only on invoices imported from KSeF."
      ],
      recipient: [
        label: gettext_noop("Recipient"),
        description:
          "Recipient (2): a branch or unit of the buyer the invoice is meant for. Another recipient is stated " <>
            "with the other role and the description \"Odbiorca\"."
      ],
      original_entity: [
        label: gettext_noop("Original entity"),
        description: "Original entity (3): taken over by the seller. Only on invoices imported from KSeF."
      ],
      co_buyer: [
        label: gettext_noop("Additional buyer"),
        description:
          "Additional buyer (4), with an optional share in percent; the rest belongs to the buyer, " <>
            "and without shares all buyers have equal parts."
      ],
      issuer: [
        label: gettext_noop("Invoice issuer"),
        description: "Issuer (5) acting for the seller. Only on invoices imported from KSeF."
      ],
      payer: [
        label: gettext_noop("Payer"),
        description: "Payer (6): pays the invoice for the buyer."
      ],
      local_government_issuer: [
        label: gettext_noop("Local government unit – issuer"),
        description: "Local government unit issuing for the seller (7). Only on invoices imported from KSeF."
      ],
      local_government_unit: [
        label: gettext_noop("Local government unit – recipient"),
        description:
          "Local government unit of the buyer (8), such as a school of a municipality. Requires its NIP or " <>
            "internal ID; the buyer is then marked as a local government (JST)."
      ],
      vat_group_member_issuer: [
        label: gettext_noop("VAT group member – issuer"),
        description: "VAT group member issuing for the seller (9). Only on invoices imported from KSeF."
      ],
      vat_group_member: [
        label: gettext_noop("VAT group member – recipient"),
        description:
          "VAT group member of the buyer (10). Requires its NIP or internal ID; the buyer is then " <>
            "marked as a VAT group (GV)."
      ],
      employee: [
        label: gettext_noop("Employee"),
        description: "Employee of the buyer (11)."
      ],
      other: [
        label: gettext_noop("Other role"),
        description: "Another role, described in role_description."
      ]
    ]

  @codes %{
    factor: "1",
    recipient: "2",
    original_entity: "3",
    co_buyer: "4",
    issuer: "5",
    payer: "6",
    local_government_issuer: "7",
    local_government_unit: "8",
    vat_group_member_issuer: "9",
    vat_group_member: "10",
    employee: "11"
  }
  @roles_by_code Map.new(@codes, fn {role, code} -> {code, role} end)

  @issuable [
    :recipient,
    :co_buyer,
    :payer,
    :local_government_unit,
    :vat_group_member,
    :employee,
    :other
  ]

  @doc "Returns the translated label of a role."
  @spec label(t() | nil) :: String.t() | nil
  def label(nil), do: nil
  def label(role), do: Gettext.gettext(Firmowid.Gettext, super(role))

  @doc "Returns the FA(3) `Rola` code of a role, or nil for `:other` (`RolaInna`)."
  @spec code(t()) :: String.t() | nil
  def code(role), do: Map.get(@codes, role)

  @doc "Returns the role of an FA(3) `Rola` code."
  @spec from_code(String.t()) :: {:ok, t()} | :error
  def from_code(code), do: Map.fetch(@roles_by_code, code)

  @doc "Roles on the buyer's side, which an invoice issued in Firmowid offers."
  @spec issuable() :: [t()]
  def issuable, do: @issuable

  @doc "Roles a party's KSeF access requires a NIP or internal ID for (FA(3) `JST` and `GV` markers)."
  @spec requires_identifier?(t()) :: boolean()
  def requires_identifier?(role), do: role in [:local_government_unit, :vat_group_member]
end
