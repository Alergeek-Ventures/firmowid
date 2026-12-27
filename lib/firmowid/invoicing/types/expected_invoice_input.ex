defmodule Firmowid.Invoicing.Types.ExpectedInvoiceInput do
  @moduledoc """
  Editable input of an expected invoice: the fields of `Firmowid.Invoicing.Types.ProFormaInput`
  without its number and due date, with the planned issue date and the payment term in days.
  """
  use Ash.Type.NewType,
    subtype_of: :map,
    constraints: [
      preserve_nil_values?: true,
      fields:
        Firmowid.Invoicing.Types.ProFormaInput.subtype_constraints()[:fields]
        |> Keyword.drop([:number, :due_date])
        |> Keyword.put(:payment_days,
          type: :integer,
          constraints: [min: 0, max: 3650],
          description: "The payment term in days, counted from the day the invoice is issued, such as 14."
        )
        |> Keyword.put(:issue_date,
          type: :date,
          description: "The day the invoice is planned to be issued, today or later."
        )
    ]

  @doc "The fields an expected invoice is entered with."
  @spec fields() :: [atom()]
  def fields, do: Keyword.keys(subtype_constraints()[:fields])
end
