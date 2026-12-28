defmodule FirmowidWeb.DesignSystem.Components.Alert do
  @moduledoc """
  Inline notice that stays on the page, as opposed to a transient toast.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  import FirmowidUI.Components.FigmaIcon

  @doc """
  Renders an inline alert. `danger` is announced immediately (`role="alert"`);
  the other tones are polite status messages.
  """
  @spec alert(map()) :: Phoenix.LiveView.Rendered.t()
  variant :tone, ~w(neutral success danger), default: "neutral"

  styles :tone,
    neutral: "border border-grey-200 bg-white text-grey-900",
    success: "bg-moss-100 text-moss-900",
    danger: "bg-brick-100 text-brick-900"

  variant :placement, ~w(below end),
    default: "below",
    doc: "where the actions stand: under the text, or (from 1024px) at its right"

  styles :placement, end: "lg:items-center"

  styles :placement,
         [
           below: "flex-col",
           end: "flex-col lg:flex-row lg:items-center lg:justify-between lg:gap-3"
         ],
         part: "content"

  styles :placement, [below: "mt-2", end: "mt-2 lg:mt-0 lg:shrink-0"], part: "actions"

  attr :title, :string, default: nil
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true
  slot :actions

  def alert(assigns) do
    ~H"""
    <div
      role={if(@tone == "danger", do: "alert", else: "status")}
      data-tone={@tone}
      data-placement={@placement}
      class={[
        "fw-alert flex gap-3 rounded-lg p-4 text-sm in-data-invoice-screen:leading-snug",
        @class
      ]}
      {@rest}
    >
      <.figma_icon :if={@tone == "neutral"} name="info" class="size-5 shrink-0 text-grey-700" />
      <.figma_icon :if={@tone == "success"} name="circle_check" class="size-5 shrink-0 text-moss-700" />
      <.figma_icon
        :if={@tone == "danger"}
        name="alert_triangle"
        class="size-5 shrink-0 text-brick-700"
      />
      <div class="fw-alert-content flex min-w-0 flex-1 gap-1">
        <p :if={@title} class="font-medium">{@title}</p>
        <div>{render_slot(@inner_block)}</div>
        <div :if={@actions != []} class="fw-alert-actions flex flex-wrap gap-2">
          {render_slot(@actions)}
        </div>
      </div>
    </div>
    """
  end
end
