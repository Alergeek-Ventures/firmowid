defmodule FirmowidUI.Components.Link do
  @moduledoc """
  App-owned link primitive for the design system.

  The component supports three visual kinds:

  - `kind="unstyled"` for semantic links that keep local styling
  - `kind="text"` for Figma-aligned text links
  - `kind="button"` for links styled like design-system buttons

  The supported navigation targets are explicit:

  - `navigate` for LiveView navigation
  - `patch` for in-place LiveView URL updates
  - `redirect` for full document navigation to internal routes
  - `external` for absolute external URLs (`http://` or `https://`)
  - `mailto` for e-mail links

  Invalid attribute combinations, such as two targets or a variant on a non-button
  link, are intentionally not handled by fallback clauses: they raise a function
  clause error, so the supported API should be treated as strict and explicit.
  """

  use FirmowidUI, :html
  use FirmowidUI.Primitive

  alias Phoenix.LiveView.Rendered

  @button_variants ~w(special primary tertiary secondary outline ghost destructive success plain)
  # The variants the shared button rules style (link too, though no caller uses it on a link).
  @styled_variants FirmowidUI.Utilities.ButtonStyles.__primitive_variant__(:variant).values
  @accents ~w(rust teal)
  @kinds ~w(unstyled text button)
  @sizes ~w(big small)

  @doc """
  Renders a design-system link.

  ## Examples

      <.link kind="unstyled" navigate={~p"/ustawienia"}>Ustawienia</.link>
      <.link kind="text" patch={~p"/zarzadzanie/projekty?archiwum=1"} size="small">Archiwum</.link>
      <.link kind="button" navigate={~p"/zarzadzanie/projekty/dodaj"} variant="tertiary">
        Dodaj projekt
      </.link>
      <.link redirect={~p"/auth/user/google"} kind="button" variant="outline">
        Kontynuuj z Google
      </.link>
      <.link kind="unstyled" external="https://firmowid.pl">Firmowid</.link>
      <.link kind="unstyled" mailto="contact@alergeek.ventures">Skontaktuj się</.link>
  """
  @spec link(map()) :: Rendered.t()
  attr :class, :any, default: nil, doc: "Additional classes merged into the component."

  attr :rest, :global,
    include:
      ~w(aria-label target rel download phx-click phx-disable-with referrerpolicy style data-landing-cta data-landing-plan data-landing-billing-period)

  attr :kind, :string,
    values: @kinds,
    required: true,
    doc: "Visual kind of the link."

  attr :size, :string,
    default: "big",
    values: @sizes,
    doc: "Figma-aligned size modifier shared by text and button links."

  attr :variant, :any,
    default: nil,
    doc:
      "Design-system button variant. Supported only for `kind=\"button\"` and expected to be one of #{inspect(@button_variants)}."

  attr :accent, :any,
    default: nil,
    doc: "Accent used by button links that support multiple colorways and expected to be one of #{inspect(@accents)}."

  attr :navigate, :any, default: nil
  attr :patch, :any, default: nil
  attr :redirect, :string, default: nil
  attr :external, :string, default: nil
  attr :mailto, :string, default: nil

  slot :inner_block, required: true

  # The text kind is its own primitive (link_text/1), so its size exports to Doop; a variant, an
  # accent or another size on it has no clause, as before.
  def link(%{kind: "text", variant: nil, accent: nil, size: size} = assigns) when size in @sizes do
    assigns = assign(assigns, :href, href(assigns))

    ~H"""
    <.link_text
      navigate={@navigate}
      patch={@patch}
      href={@href}
      size={@size}
      class={@class}
      {@rest}
    >{render_slot(@inner_block)}</.link_text>
    """
  end

  def link(assigns) do
    assigns =
      assigns
      |> assign(:href, href(assigns))
      |> assign(:link_classes, link_classes(assigns))

    ~H"""
    <Phoenix.Component.link
      navigate={@navigate}
      patch={@patch}
      href={@href}
      {button_data(assigns)}
      class={[@link_classes, @class]}
      {@rest}
    >{render_slot(@inner_block)}</Phoenix.Component.link>
    """
  end

  defp href(%{patch: nil, redirect: nil, external: nil, mailto: nil}), do: nil
  defp href(%{navigate: nil, redirect: nil, external: nil, mailto: nil}), do: nil

  defp href(%{navigate: nil, patch: nil, redirect: redirect, external: nil, mailto: nil}), do: redirect

  defp href(%{navigate: nil, patch: nil, redirect: nil, external: "http://" <> _ = external, mailto: nil}), do: external

  defp href(%{navigate: nil, patch: nil, redirect: nil, external: "https://" <> _ = external, mailto: nil}), do: external

  defp href(%{navigate: nil, patch: nil, redirect: nil, external: nil, mailto: mailto})
       when is_binary(mailto) and byte_size(mailto) > 0, do: "mailto:" <> mailto

  defp link_classes(%{kind: "unstyled", variant: nil, accent: nil}), do: nil

  # The shared button styles (FirmowidUI.Utilities.ButtonStyles) key on the markers and data-*.
  # Any other variant or size, or an accent the primary and link variants lack, has no clause, as
  # the moduledoc promises (ButtonStyles raised on them before the styles moved to CSS).
  defp link_classes(%{kind: "button", variant: variant, size: size, accent: accent})
       when variant in [nil | @styled_variants] and size in @sizes and
              (variant not in [nil, "primary", "link"] or accent in [nil | @accents]) do
    "fw-button-size fw-button-variant inline-flex items-center justify-center whitespace-nowrap select-none border transition duration-100 ease-out cursor-pointer active:scale-97 disabled:pointer-events-none disabled:cursor-default phx-click-loading:opacity-75 phx-click-loading:cursor-default"
  end

  defp button_data(%{kind: "button"} = assigns),
    do: ["data-size": assigns.size, "data-variant": assigns.variant || "primary", "data-accent": assigns.accent]

  defp button_data(_assigns), do: []

  @doc """
  Renders the `kind="text"` link of `link/1` (Figma's "Link": Geist Medium, grey-700, darker on
  hover and rust while pressed). Pages call `link/1`, which checks the target and builds `href`.
  """
  @spec link_text(map()) :: Rendered.t()
  attr :navigate, :any, default: nil
  attr :patch, :any, default: nil
  attr :href, :any, default: nil
  variant :size, ~w(big small), default: "big", doc: "Figma-aligned size modifier."
  attr :class, :any, default: nil

  attr :rest, :global,
    include:
      ~w(aria-label target rel download phx-click phx-disable-with referrerpolicy style data-landing-cta data-landing-plan data-landing-billing-period)

  slot :inner_block, required: true

  styles :size,
    big: "text-base in-data-invoice-screen:leading-[21px]",
    small: "text-sm in-data-invoice-screen:leading-4.5"

  def link_text(assigns) do
    ~H"""
    <Phoenix.Component.link
      navigate={@navigate}
      patch={@patch}
      href={@href}
      data-size={@size}
      class={[
        "fw-link-text inline-flex items-center justify-center gap-1 font-medium whitespace-nowrap text-grey-700 transition duration-100 ease-out select-none hover:text-grey-900 active:text-rust-700 [&>svg]:size-4",
        @class
      ]}
      {@rest}
    >{render_slot(@inner_block)}</Phoenix.Component.link>
    """
  end
end
