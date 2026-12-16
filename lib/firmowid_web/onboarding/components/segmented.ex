defmodule FirmowidWeb.Onboarding.Components.Segmented do
  @moduledoc """
  The segmented control of the sign-up form (Figma "Segmented control"): a bordered bar of
  two or more segments, one of them selected and filled grey. It is a group of toggle buttons
  that tell the server which value was chosen.

  The app's `segmented_control` is another thing, dark pills for scoping a list, so this one
  stays in the feature.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.Rendered

  @doc "Renders the control under its label."
  @spec segmented(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :label, :string, required: true

  attr :event, :string,
    required: true,
    doc: "the event a segment sends, with its value as `choice`"

  attr :selected, :string, default: nil, doc: "the value of the selected segment"

  slot :segment, required: true do
    attr :value, :string, required: true
  end

  def segmented(assigns) do
    ~H"""
    <div class="flex flex-col gap-2">
      <p id={@id <> "-label"} class="text-sm/5 font-medium text-grey-900">{@label}</p>
      <div
        id={@id}
        role="group"
        aria-labelledby={@id <> "-label"}
        class="flex h-9 gap-0.5 overflow-clip rounded border border-grey-200 max-md:h-12"
      >
        <.button
          :for={segment <- @segment}
          variant="unstyled"
          type="button"
          aria-pressed={to_string(@selected == segment.value)}
          phx-click={@event}
          phx-value-choice={segment.value}
          class={[
            "flex h-full min-w-0 flex-1 cursor-pointer items-center justify-center rounded-[2px] px-3 text-sm font-medium whitespace-nowrap transition-colors duration-100 ease-out",
            if(@selected == segment.value,
              do: "bg-grey-200 text-grey-900",
              else: "text-grey-700 hover:bg-grey-100"
            )
          ]}
        >
          {render_slot(segment)}
        </.button>
      </div>
    </div>
    """
  end
end
