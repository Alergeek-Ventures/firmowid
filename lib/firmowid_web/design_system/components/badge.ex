defmodule FirmowidWeb.DesignSystem.Components.Badge do
  @moduledoc """
  Status badge: a 24px tag with a pastel tint and deep text, one tone per meaning.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  @doc """
  Renders a status badge. `cost` and `sales` follow the ledger side; `success` and
  `danger` mark outcomes and `partial` what is only partly done; everything else is `neutral`.
  """
  @spec badge(map()) :: Phoenix.LiveView.Rendered.t()
  variant :tone, ~w(neutral success partial danger cost sales), default: "neutral"

  styles :tone,
    neutral: "bg-grey-200 text-grey-800",
    success: "bg-moss-200 text-moss-900",
    partial: "bg-amber-200 text-amber-900",
    danger: "bg-brick-200 text-brick-800",
    cost: "bg-rust-200 text-rust-900",
    sales: "bg-teal-200 text-teal-900"

  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  def badge(assigns) do
    ~H"""
    <span
      data-tone={@tone}
      class={[
        "fw-badge inline-flex h-6 shrink-0 items-center gap-1 rounded-md px-2 text-xs font-medium whitespace-nowrap [&>svg]:size-3.5",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end
end
