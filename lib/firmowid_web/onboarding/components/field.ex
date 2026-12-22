defmodule FirmowidWeb.Onboarding.Components.Field do
  @moduledoc """
  A field of the sign-up form (Figma "Pole formularza"): the label above the input and an
  optional hint under it, 6px below the input. The input itself is the app's `FirmowidUI.Components.Inputs.input/1`.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Inputs, only: [input: 1]

  alias Phoenix.LiveView.Rendered

  @doc "Renders the field."
  @spec onboarding_field(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  attr :type, :string, default: "text"
  attr :hint, :string, default: nil

  attr :input_class, :any,
    default: nil,
    doc: "classes added to the input, such as room for an icon inside it"

  attr :invalid, :boolean,
    default: false,
    doc: "marks the input invalid for assistive technology; the message is the caller's"

  attr :error, :string,
    default: nil,
    doc: "a message under the input, which also marks it invalid"

  attr :rest, :global,
    include: ~w(autocomplete disabled maxlength placeholder required readonly aria-describedby phx-hook phx-debounce)

  def onboarding_field(assigns) do
    assigns = assign(assigns, :described_by, described_by(assigns))

    ~H"""
    <%!-- The caption (a hint or an error) stands 6px under the field, as far as the label stands above it. --%>
    <div class="flex flex-col gap-1.5">
      <div class="flex flex-col gap-1.5">
        <label for={@id} class="text-sm/[1.35] text-grey-700">{@label}</label>
        <.input
          id={@id}
          name={@name}
          value={@value}
          type={@type}
          errors={if(@invalid or @error, do: [""], else: [])}
          show_error={false}
          input_class={
            [
              # In the flow's Figma what is typed is black, a shade darker than in the app's inputs, and the
              # frame of a wrong field a shade lighter.
              "not-disabled:text-black! aria-invalid:border-brick-600! disabled:cursor-not-allowed disabled:bg-grey-100 disabled:text-grey-600",
              @input_class
            ]
          }
          aria-describedby={@described_by}
          {Map.delete(@rest, :"aria-describedby")}
        />
      </div>
      <p :if={@error} id={"#{@id}-error"} class="text-xs/4 font-medium text-brick-700">
        {@error}
      </p>
      <p :if={@hint} id={"#{@id}-hint"} class="text-xs/4 text-grey-600">{@hint}</p>
    </div>
    """
  end

  defp described_by(%{error: error, id: id}) when is_binary(error), do: "#{id}-error"
  defp described_by(%{hint: hint, id: id}) when is_binary(hint), do: "#{id}-hint"
  defp described_by(%{rest: rest}), do: rest[:"aria-describedby"]
end
