defmodule FirmowidUI.Utilities.ButtonStyles do
  @moduledoc """
  The size and variant styles button-like controls share (`Button`, `Link kind="button"`,
  `IconButton`). A control carries the marker classes `fw-button-size` and `fw-button-variant`
  on its root with `data-size`, `data-variant` and `data-accent`; the rules live in
  `assets/css/primitives.css` (`FirmowidUI.Primitive`).
  """

  use FirmowidUI.Primitive.Styles

  shared :size, ~w(big small), default: "big", marker: "fw-button-size"

  shared :variant,
         ~w(special plain primary tertiary secondary outline ghost link destructive success),
         default: "primary",
         marker: "fw-button-variant"

  # The primary and link variants default to rust, tertiary to grey.
  shared :accent, [nil, "rust", "teal"], default: nil, marker: "fw-button-variant"

  styles :size,
    big: "h-9 gap-1.5 rounded-sm px-2.25 py-1.5 text-base/none font-medium [&>svg]:size-5",
    small: "h-7.5 gap-1.5 rounded-sm px-1.75 py-1.5 text-sm/none font-medium [&>svg]:size-4"

  styles :variant,
    special:
      "border-transparent bg-black text-white hover:bg-rust-700 active:bg-rust-800 disabled:bg-grey-800 disabled:text-grey-400",
    plain: "border-transparent bg-transparent",
    primary:
      "border-transparent bg-rust-700 text-white hover:bg-rust-800 active:bg-rust-900 disabled:bg-rust-500 disabled:text-rust-200",
    tertiary:
      "border-transparent bg-grey-200 text-grey-900 hover:bg-grey-300 active:bg-grey-400 disabled:bg-grey-100 disabled:text-grey-600",
    secondary:
      "border-transparent bg-grey-700 text-white hover:bg-grey-800 active:bg-grey-900 disabled:bg-grey-600 disabled:text-grey-300",
    outline: "border-grey-200 text-grey-900 hover:bg-grey-200 active:bg-grey-300 disabled:text-grey-600",
    ghost:
      "border-transparent text-grey-900 hover:bg-grey-200 active:bg-grey-700 active:text-white disabled:text-grey-600",
    # No fill in any state, only the text takes the ledger colour on hover. DESIGN.md (Easing): it
    # fades 100ms both ways on the standard ease-in-out curve, since the theme's ease-out makes the
    # return look like a jump. Phones: a centred, invisible box of at least 44 x 44px (or the
    # control's own size when larger) takes the taps, without moving the layout.
    link:
      "border-transparent bg-transparent text-grey-900 ease-[cubic-bezier(0.4,0,0.2,1)]! hover:text-rust-700 active:text-rust-800 disabled:text-grey-600 max-md:relative max-md:before:absolute max-md:before:top-1/2 max-md:before:left-1/2 max-md:before:size-full max-md:before:min-h-11 max-md:before:min-w-11 max-md:before:-translate-1/2",
    destructive:
      "border-transparent bg-brick-200 text-brick-800 hover:bg-brick-300 active:bg-brick-400 disabled:text-brick-500",
    success: "border-transparent bg-moss-200 text-moss-800 hover:bg-moss-300 active:bg-moss-400 disabled:text-moss-500"

  styles [variant: "primary", accent: "teal"],
         "bg-teal-700 hover:bg-teal-800 active:bg-teal-900 disabled:bg-teal-500 disabled:text-teal-200"

  styles [variant: "tertiary", accent: "rust"],
         "bg-rust-200 text-rust-900 hover:bg-rust-300 active:bg-rust-400 disabled:bg-rust-100 disabled:text-rust-600"

  styles [variant: "tertiary", accent: "teal"],
         "bg-teal-200 text-teal-900 hover:bg-teal-300 active:bg-teal-400 disabled:bg-teal-100 disabled:text-teal-600"

  # Restates disabled, which comes after hover and active in the link's own rule, so the teal
  # hover does not outrank it.
  styles [variant: "link", accent: "teal"],
         "hover:text-teal-600 active:text-teal-700 disabled:text-grey-600"

  @doc """
  Figma "Main buttons" Size=Mobile (48px): on phones it takes over from the
  control's own size. Add it to the control's classes. The padding is Figma's
  12px less the 1px border, which Figma draws inside it.
  """
  @spec phone_size_classes() :: String.t()
  def phone_size_classes do
    "max-md:h-12 max-md:gap-2 max-md:p-2.75 max-md:text-base/[normal] max-md:[&>svg]:size-5"
  end
end
