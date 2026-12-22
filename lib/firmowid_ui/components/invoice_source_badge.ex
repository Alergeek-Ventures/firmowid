defmodule FirmowidUI.Components.InvoiceSourceBadge do
  @moduledoc """
  Invoice source badge implementation for the design system.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  alias Phoenix.LiveView.Rendered

  @doc """
  Renders an invoice source badge.
  """
  @spec invoice_source_badge(map()) :: Rendered.t()
  variant :variant, ~w(cost_external cost_ksef pro_forma sales sales_draft sales_ksef),
    default: "cost_external",
    doc: "Visual invoice badge variant."

  variant :size, ~w(small big),
    default: "small",
    doc: "Size modifier for compact table and larger header contexts."

  attr :class, :any, default: nil, doc: "Additional classes merged into the badge root."
  attr :rest, :global, include: ~w(aria-label title phx-click phx-hook id data-test-id)

  styles :size, small: "h-6 w-9 rounded-[2.286px]", big: "h-8 w-12 rounded-sm"

  styles :variant,
    cost_external: "bg-rust-200",
    cost_ksef: "bg-rust-200",
    pro_forma: "bg-teal-200",
    sales: "bg-teal-200",
    sales_draft: "bg-teal-200",
    sales_ksef: "bg-teal-200"

  styles :size, [small: "size-4", big: "size-5"], part: "icon"
  styles :size, [small: "text-[10px] leading-[1.55]", big: "text-xs/[1.4]"], part: "ksef"
  styles :variant, [cost_ksef: "text-[#013066]", sales_ksef: "text-black"], part: "ksef"

  def invoice_source_badge(assigns) do
    assigns =
      assigns
      |> assign_new(:class, fn -> nil end)
      |> assign_new(:rest, fn -> %{} end)

    ~H"""
    <div
      data-size={@size}
      data-variant={@variant}
      class={[
        "fw-invoice-source-badge relative inline-flex shrink-0 items-center justify-center",
        @class
      ]}
      {@rest}
    >
      <span class="sr-only">
        {case @variant do
          "cost_external" -> gettext("Invoice from outside KSeF")
          "cost_ksef" -> gettext("Invoice from the National e-Invoice System")
          "pro_forma" -> gettext("Pro forma issued in Firmowid")
          "sales" -> gettext("Invoice issued in Firmowid")
          "sales_draft" -> gettext("Draft being issued in Firmowid")
          "sales_ksef" -> gettext("Invoice from the National e-Invoice System")
        end}
      </span>
      <Lucideicons.file_input
        :if={@variant == "cost_external"}
        class="fw-invoice-source-badge-icon text-rust-700"
      />
      <Lucideicons.file_pen_line
        :if={@variant in ["sales", "sales_draft"]}
        class="fw-invoice-source-badge-icon text-teal-800"
      />
      <%!-- A document waiting for a payment, unlike the pen of an invoice being written. --%>
      <Lucideicons.file_clock
        :if={@variant == "pro_forma"}
        class="fw-invoice-source-badge-icon text-teal-800"
      />
      <span
        :if={@variant in ["cost_ksef", "sales_ksef"]}
        class="fw-invoice-source-badge-ksef font-semibold tracking-tight"
      >
        KS<span class="text-[#e70012]">e</span>F
      </span>
    </div>
    """
  end
end
