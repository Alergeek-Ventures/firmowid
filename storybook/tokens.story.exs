defmodule Storybook.Tokens do
  @moduledoc false
  use PhoenixStorybook.Story, :page

  alias FirmowidUI.Components.Button

  @palettes ~w(grey rust teal moss brick amber)
  @steps ~w(50 100 200 300 400 500 600 700 800 900 950)
  @text_sizes [
    {"text-caps-sm", "11px"},
    {"text-xs", "12px"},
    {"text-sm", "14px"},
    {"text-base", "16px"},
    {"text-h5", "18px"},
    {"text-lg", "20px"},
    {"text-xl", "23px"},
    {"text-2xl", "27px"},
    {"text-3xl", "40px"},
    {"page-title", "40/48 · phone 32/38"}
  ]
  @radii ~w(rounded-xs rounded-sm rounded-[8px] rounded-[1rem] rounded-full)
  @roles [
    {"role-section", "20/28 600"},
    {"role-subpage-title", "27/32 600"},
    {"role-tile-title", "18/26 500"},
    {"role-subsection", "14/20 600"},
    {"role-card-title", "16/24 500"},
    {"role-card-title-dense", "14/20 500"},
    {"role-lead", "16/24 400"},
    {"role-conversation", "16/24 400"},
    {"role-body", "14/20 400"},
    {"role-secondary", "rozmiar elementu, 400"},
    {"role-label", "14/20 500"},
    {"role-table-header", "14/20 400"},
    {"role-caps", "11/16 500 wersaliki"},
    {"role-amount", "14/20 500"},
    {"role-figure", "20/28 500"},
    {"role-figure-main", "27/32 600"},
    {"role-big-figure", "40/48 700"}
  ]

  def doc, do: "Tokeny z DESIGN.md: kolory, typografia, promienie, cienie i focus."

  def render(assigns) do
    assigns =
      assign(assigns,
        palettes: @palettes,
        steps: @steps,
        text_sizes: @text_sizes,
        radii: @radii,
        roles: @roles
      )

    ~H"""
    <div class="flex flex-col gap-12 pb-16">
      <section class="flex flex-col gap-4">
        <h2 class="text-lg font-semibold text-grey-900">Kolory</h2>
        <div class="flex flex-col gap-2">
          <div :for={palette <- @palettes} class="flex items-center gap-1">
            <span class="w-14 text-sm text-grey-700">{palette}</span>
            <div
              :for={step <- @steps}
              class="flex h-12 flex-1 flex-col justify-end rounded-md p-1.5 text-[10px]"
              style={"background-color: var(--color-#{palette}-#{step})"}
            >
              <span class={[
                "rounded bg-white/80 px-1 text-grey-900",
                step in ~w(50 100 200 300 400) && "bg-transparent"
              ]}>
                {step}
              </span>
            </div>
          </div>
        </div>
      </section>

      <section class="flex flex-col gap-4">
        <h2 class="text-lg font-semibold text-grey-900">Typografia</h2>
        <div class="flex flex-col gap-3">
          <div :for={{class, size} <- @text_sizes} class="flex items-baseline gap-4">
            <span class="w-40 shrink-0 font-mono text-xs text-grey-600">{class} · {size}</span>
            <span class={["text-grey-900", sample_styles(class)]}>Faktura FV/10/2026 za 4 480,00 zł</span>
          </div>
        </div>
      </section>

      <section class="flex flex-col gap-4">
        <h2 class="text-lg font-semibold text-grey-900">Role tekstu</h2>
        <div class="flex flex-col gap-3">
          <div :for={{role, spec} <- @roles} class="flex items-baseline gap-4">
            <span class="w-64 shrink-0 font-mono text-xs text-grey-600">{role} · {spec}</span>
            <span class={sample_styles(role)}>Faktura FV/10/2026 za 4 480,00 zł</span>
          </div>
        </div>
      </section>

      <section class="flex flex-col gap-4">
        <h2 class="text-lg font-semibold text-grey-900">Promienie, cienie i focus</h2>
        <div class="flex flex-wrap gap-6">
          <div
            :for={radius <- @radii}
            class={[
              "flex size-24 items-center justify-center border border-grey-200 bg-white",
              sample_styles(radius)
            ]}
          >
            <span class="font-mono text-xs text-grey-600">{radius}</span>
          </div>
          <div class="flex size-24 items-center justify-center rounded-md bg-white shadow-card">
            <span class="font-mono text-xs text-grey-600">shadow-card</span>
          </div>
          <div class="flex size-24 items-center justify-center rounded-md border border-grey-200 bg-white shadow-small">
            <span class="font-mono text-xs text-grey-600">shadow-small</span>
          </div>
          <div class="flex size-24 items-center justify-center rounded-md bg-white shadow-floating">
            <span class="font-mono text-xs text-grey-600">shadow-floating</span>
          </div>
          <div class="flex size-24 items-center justify-center rounded-md bg-white shadow-sheet">
            <span class="font-mono text-xs text-grey-600">shadow-sheet</span>
          </div>
          <div class="flex items-center gap-4 rounded-lg bg-black p-4 [--focus-ring:var(--color-white)]">
            <Button.button
              type="button"
              variant="outline"
              size="small"
              class="border-white/30 text-white"
            >
              Tab tutaj (ciemne tło)
            </Button.button>
          </div>
        </div>
      </section>
    </div>
    """
  end

  # The token classes come from the lists above; Tailwind generates them because this file is a source.
  defp sample_styles(token_class), do: token_class
end
