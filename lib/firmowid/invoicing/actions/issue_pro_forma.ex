defmodule Firmowid.Invoicing.Actions.IssueProForma do
  @moduledoc """
  Validates a pro forma's data, and issues it unless run with `preview?: true`.

  The data is validated as a VAT invoice sold today, which the pro forma would become. The number
  belongs to a sequence of its own and is not checked against the invoices.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.LocalDate

  @impl true
  def run(input, action_opts, context) do
    opts = Ash.Context.to_opts(context)
    {number, data} = Map.pop(input.arguments.pro_forma, :number)
    invoice = Map.merge(data, %{ksef_invoice_kind: :vat, sale_date: LocalDate.today()})

    with {:ok, preview} <- Invoicing.preview_sales_invoice(%{invoice: invoice}, opts) do
      document = %{Document.from_preview(preview) | invoice_number: number}

      if action_opts[:preview?],
        do: {:ok, document},
        else: issue(document, input.arguments[:confirmation_id], opts)
    end
  end

  # The input's type trims the number and makes an empty one nil.
  defp issue(document, confirmation_id, opts) do
    number = document.invoice_number || Invoicing.next_pro_forma_number(document.issue_date, opts)

    %{document | invoice_number: number}
    |> Document.attributes()
    |> Map.put(:confirmation_id, confirmation_id)
    |> Invoicing.issue_pro_forma(opts)
  end
end
