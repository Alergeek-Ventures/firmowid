defmodule Firmowid.Invoicing.Counterparty.AssistantActions do
  @moduledoc "What the assistant does with a counterparty beyond the actions the forms use."
  use Spark.Dsl.Fragment, of: Ash.Resource

  alias Firmowid.Invoicing.Actions.EditListedFields
  alias Firmowid.Invoicing.Counterparty.Actions.LookUpCompany

  @editable_fields ~w(type tax_id internal_id full_name given_name surname pesel display_name address country
                      is_different_mail_address mail_address mail_country email phone description krs regon)a

  @doc "The details a person may set, by the forms or by the assistant."
  @spec editable_fields() :: [atom()]
  def editable_fields, do: @editable_fields

  code_interface do
    define :look_up_company, args: [:nip]
    define :edit, args: [:id, :changes]
  end

  actions do
    action :look_up_company, :map do
      description "Read a Polish business's name, address, KRS and REGON numbers from the public registers by NIP."

      constraints fields: [
                    nip: [type: :string],
                    name: [type: :string],
                    address: [type: :string],
                    krs: [type: :string],
                    regon: [type: :string],
                    registers: [
                      type: :map,
                      constraints: [
                        fields: [krs: [type: :atom], ceidg: [type: :atom], gus: [type: :atom]]
                      ]
                    ],
                    entries: [
                      type: {:array, :map},
                      constraints: [
                        items: [
                          fields: [
                            register: [type: :atom],
                            name: [type: :string],
                            address: [type: :string],
                            regon: [type: :string]
                          ]
                        ]
                      ]
                    ]
                  ]

      argument :nip, :string, allow_nil?: false

      run LookUpCompany
    end

    action :edit do
      description "Change the listed fields of a counterparty and leave the others."
      argument :id, :uuid_v7, allow_nil?: false

      argument :changes, {:array, :map} do
        allow_nil? false

        description "One entry per field that changes: its new value as text, or null to clear it."

        constraints min_length: 1,
                    items: [
                      fields: [
                        field: [
                          type: :atom,
                          constraints: [one_of: @editable_fields],
                          allow_nil?: false
                        ],
                        value: [type: :string]
                      ]
                    ]
      end

      run EditListedFields
    end
  end
end
