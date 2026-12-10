defmodule FirmowidUI.Utilities.ButtonStyles do
  @moduledoc false

  @doc "Returns the shared design-system size classes for button-like controls."
  @spec size_classes(String.t()) :: String.t()
  def size_classes("big") do
    "h-9 gap-1.5 rounded-sm px-2.25 py-1.5 text-base/none font-medium [&>svg]:size-5"
  end

  def size_classes("small") do
    "h-7.5 gap-1.5 rounded-sm px-1.75 py-1.5 text-sm/none font-medium [&>svg]:size-4"
  end

  @doc """
  Figma "Main buttons" Size=Mobile (48px): on phones it takes over from the
  control's own size. Add it to the control's classes. The padding is Figma's
  12px less the 1px border, which Figma draws inside it.
  """
  @spec phone_size_classes() :: String.t()
  def phone_size_classes do
    "max-md:h-12 max-md:gap-2 max-md:p-2.75 max-md:text-base/[normal] max-md:[&>svg]:size-5"
  end

  @doc """
  Returns the shared design-system variant classes for button-like controls.

  The primary variant defaults to the rust accent.
  """
  @spec variant_classes(String.t(), String.t() | nil) :: [String.t()]
  def variant_classes("special", _accent) do
    [
      "border-transparent",
      "bg-black text-white",
      "hover:bg-rust-700 active:bg-rust-800",
      "disabled:bg-grey-800 disabled:text-grey-400"
    ]
  end

  def variant_classes("plain", _accent) do
    [
      "border-transparent",
      "bg-transparent"
    ]
  end

  def variant_classes("icon", _accent) do
    [
      "border border-transparent",
      "bg-transparent text-grey-700",
      "inline-flex items-center justify-center rounded-sm transition-colors",
      "hover:border-grey-700 active:text-grey-100 active:bg-grey-700"
    ]
  end

  def variant_classes("primary", accent) when accent in [nil, "rust"] do
    [
      "border-transparent",
      "bg-rust-700 text-white",
      "hover:bg-rust-800 active:bg-rust-900",
      "disabled:bg-rust-500 disabled:text-rust-200"
    ]
  end

  def variant_classes("primary", "teal") do
    [
      "border-transparent",
      "bg-teal-700 text-white",
      "hover:bg-teal-800 active:bg-teal-900",
      "disabled:bg-teal-500 disabled:text-teal-200"
    ]
  end

  def variant_classes("tertiary", "teal") do
    [
      "border-transparent",
      "bg-teal-200 text-teal-900",
      "hover:bg-teal-300 active:bg-teal-400",
      "disabled:bg-teal-100 disabled:text-teal-600"
    ]
  end

  def variant_classes("tertiary", "rust") do
    [
      "border-transparent",
      "bg-rust-200 text-rust-900",
      "hover:bg-rust-300 active:bg-rust-400",
      "disabled:bg-rust-100 disabled:text-rust-600"
    ]
  end

  def variant_classes("tertiary", _accent) do
    [
      "border-transparent",
      "bg-grey-200 text-grey-900",
      "hover:bg-grey-300 active:bg-grey-400",
      "disabled:bg-grey-100 disabled:text-grey-600"
    ]
  end

  def variant_classes("filter", _accent) do
    [
      "h-fit",
      "bg-grey-100 border-grey-200 text-grey-700 inline-flex
      items-center justify-center gap-2 rounded-full border px-2 py-1 text-sm/tight font-medium transition-colors",
      "data-active:bg-grey-700 data-active:border-grey-700 data-active:text-white",
      "data-active:hover:bg-grey-700 hover:bg-grey-200"
    ]
  end

  def variant_classes("secondary", _accent) do
    [
      "border-transparent",
      "bg-grey-700 text-white",
      "hover:bg-grey-800 active:bg-grey-900",
      "disabled:bg-grey-600 disabled:text-grey-300"
    ]
  end

  def variant_classes("outline", _accent) do
    [
      "border-grey-200 text-grey-900",
      "hover:bg-grey-200 active:bg-grey-300",
      "disabled:text-grey-600"
    ]
  end

  def variant_classes("ghost", _accent) do
    [
      "border-transparent text-grey-900",
      "hover:bg-grey-200 active:bg-grey-700 active:text-white",
      "disabled:text-grey-600"
    ]
  end

  def variant_classes("link", accent) do
    [
      "border-transparent bg-transparent text-grey-900",
      # DESIGN.md (Easing): the link fades 100ms both ways on the standard ease-in-out curve, since the
      # theme's ease-out makes the return to the resting colour look like a jump.
      "ease-[cubic-bezier(0.4,0,0.2,1)]!",
      link_hover_classes(accent),
      "disabled:text-grey-600",
      # Phones: the control keeps its look, but a centred, invisible box of at least 44 x 44px
      # (or the control's own size when larger) takes the taps, without moving the layout.
      "max-md:relative max-md:before:absolute max-md:before:top-1/2 max-md:before:left-1/2 max-md:before:size-full max-md:before:min-h-11 max-md:before:min-w-11 max-md:before:-translate-1/2"
    ]
  end

  def variant_classes("destructive", _accent) do
    [
      "border-transparent",
      "bg-brick-200 text-brick-800",
      "hover:bg-brick-300 active:bg-brick-400",
      "disabled:text-brick-500"
    ]
  end

  def variant_classes("success", _accent) do
    [
      "border-transparent",
      "bg-moss-200 text-moss-800",
      "hover:bg-moss-300 active:bg-moss-400",
      "disabled:text-moss-500"
    ]
  end

  # The "link" variant has no fill in any state; only the text takes the ledger colour on hover.
  defp link_hover_classes(accent) when accent in [nil, "rust"], do: "hover:text-rust-700 active:text-rust-800"

  defp link_hover_classes("teal"), do: "hover:text-teal-600 active:text-teal-700"
end
