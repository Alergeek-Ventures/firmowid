defmodule FirmowidUI.Invoicing.Components.InvoiceNumber do
  @moduledoc "Invoice number input, numbering warnings and series suggestions shared by browser and MCP reviews."
  use FirmowidUI, :html

  import FirmowidUI.Components.Button

  attr :invoice_number, :string, required: true
  attr :label, :string, default: nil, doc: "names the number of a document that is not an invoice"
  attr :next_numbers, :list, default: [], doc: "the next number of each format on offer, in order"
  attr :warnings, :list, default: [], doc: "Results of `SalesInvoice.validate_number/4`."
  attr :errors, :list, default: []
  attr :submit_event, :string, default: "update_invoice_number"

  @doc "Renders a standalone number-change form with numbering warnings or series suggestions."
  @spec invoice_number(map()) :: Phoenix.LiveView.Rendered.t()
  def invoice_number(assigns) do
    ~H"""
    <div class="flex flex-col gap-3">
      <form
        id="invoice-number-form"
        phx-change="update_invoice_number"
        phx-submit={@submit_event}
      >
        <label for="invoice-number" class="mbe-2 block text-sm text-grey-600">
          {@label || gettext("Invoice number")}
        </label>
        <input
          id="invoice-number"
          type="text"
          name="invoice_number"
          value={@invoice_number}
          required
          aria-invalid={@errors != []}
          class="rounded-lg border border-grey-200 px-3 py-2 text-sm text-grey-700 inline-full placeholder:text-grey-400 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-teal-500 disabled:opacity-60"
        />
      </form>
      <p :for={error <- @errors} class="text-sm text-brick-600" role="alert">
        {error_message(error)}
      </p>
      <div :if={@warnings == [] and @next_numbers != []} class="flex flex-wrap gap-2">
        <%!-- TODO(design-review): provisional (DSL migration): chosen series now teal-500 border and teal-700
          text, others grey-600 text (before: plain tertiary and outline). Alternative: drop the classes. --%>
        <.button
          :for={next_number <- @next_numbers}
          type="button"
          phx-click="select_invoice_series"
          phx-value-number={next_number}
          variant={if(@invoice_number == next_number, do: "tertiary", else: "outline")}
          accent="teal"
          size="small"
          class={[
            if(@invoice_number == next_number,
              do: "border-teal-500 text-teal-700",
              else: "text-grey-600"
            )
          ]}
        >
          {next_number}
        </.button>
      </div>
      <div :if={@warnings != []} class="space-y-3">
        <div :for={warning <- @warnings} class="rounded-lg bg-rust-200 p-3 text-sm">
          <div class="flex items-start gap-2 text-rust-700">
            <Lucideicons.alert_triangle class="mbs-0.5 size-4 shrink-0" />
            <span>
              <%= case warning do %>
                <% {:invalid_format, _} -> %>
                  {gettext("The number format may be invalid.")}
                <% {:duplicate, _} -> %>
                  {if @label,
                    do: gettext("This number is already in use."),
                    else: gettext("This invoice number already exists.")}
                <% {:gap, _} -> %>
                  {gettext("This number creates a gap in the numbering.")}
              <% end %>
            </span>
          </div>
          <div class="ms-6 mbs-2 flex flex-wrap gap-2">
            <.button
              :for={suggestion <- warning_suggestions(warning)}
              type="button"
              phx-click="select_invoice_series"
              phx-value-number={suggestion}
              variant="tertiary"
              accent="teal"
              size="small"
              class="text-xs in-data-invoice-screen:leading-none"
            >
              {gettext("Use %{number}", number: suggestion)}
            </.button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp warning_suggestions({:invalid_format, suggestions}), do: suggestions
  defp warning_suggestions({:duplicate, suggestions}), do: suggestions
  defp warning_suggestions({:gap, expected}), do: [expected]

  defp error_message({message, options}), do: FirmowidUI.Components.Inputs.translate_error({message, options})

  defp error_message(message), do: message
end
