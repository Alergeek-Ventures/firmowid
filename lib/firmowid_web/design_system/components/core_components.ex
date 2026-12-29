defmodule FirmowidWeb.DesignSystem.Components.CoreComponents do
  @moduledoc """
  Shared UI building blocks of the app: modals, forms, uploads, dropdowns,
  avatars, back links, popovers, switches, the navbar and the JS
  commands that show and hide them.
  """
  use Phoenix.Component
  use Gettext, backend: Firmowid.Gettext
  use FirmowidWeb, :verified_routes
  use FirmowidUI.Primitive

  alias Firmowid.Blobs.Blob
  alias Firmowid.Blobs.PictureVariants
  alias FirmowidUI.Components.FigmaIcon
  alias Phoenix.HTML.Form
  alias Phoenix.HTML.FormField
  alias Phoenix.LiveView.JS

  @doc """
  Renders a modal.

  ## Examples

      <.modal id="confirm-modal">
        This is a modal.
      </.modal>

  JS commands may be passed to the `:on_cancel` to configure
  the closing/cancel event, for example:

      <.modal id="confirm" on_cancel={JS.navigate(~p"/posts")}>
        This is another modal.
      </.modal>

  """
  attr :id, :string, required: true
  attr :show, :boolean, default: false
  attr :on_cancel, JS, default: %JS{}
  attr :class, :any, default: nil

  attr :size, :string,
    values: ~w(default large),
    default: "default",
    doc:
      "large is Figma's \"Duży Modal Container\": 640px wide, 32px padding, 24px under the header, a 24px grey-500 close icon level with a 30px title row, no ring or shadow."

  slot :header,
    doc: "Title and description, as one box beside the close button, 16px clear of it."

  slot :inner_block, required: true

  def modal(assigns) do
    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      phx-show={show_modal(@id)}
      data-cancel={JS.exec(@on_cancel, "phx-remove")}
      class="relative z-60 hidden"
    >
      <div id={"#{@id}-bg"} class="fixed inset-0 bg-black/60 transition-opacity" aria-hidden="true" />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-labelledby={"#{@id}-title"}
        aria-describedby={"#{@id}-description"}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-center justify-center">
          <div class={[
            "w-full p-4 sm:p-6 lg:py-8",
            if(@size == "large", do: "max-w-172", else: "max-w-3xl"),
            @class
          ]}>
            <.focus_wrap
              id={"#{@id}-container"}
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
              class={[
                "relative hidden rounded-sm bg-white transition",
                if(@size == "large",
                  do: "p-8",
                  else: "border border-grey-700/10 p-10 shadow-small"
                )
              ]}
            >
              <%!-- Figma's header: the title box fills the row, 16px before "Button / Zamknij"
              (32×30, a 16px cross). Without a header the button floats, so the content wraps
              16px before it. --%>
              <div class={[
                "gap-4",
                cond do
                  @header == [] -> "contents"
                  @size == "large" -> "mb-6 flex items-start"
                  true -> "mb-6 flex items-start"
                end
              ]}>
                <div :if={@header != []} class="min-w-0 flex-1">{render_slot(@header)}</div>
                <button
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                  type="button"
                  class={[
                    "flex shrink-0 cursor-pointer items-center justify-center rounded-sm",
                    if(@size == "large",
                      do: "mt-0.75 size-6 text-grey-500 hover:text-grey-900",
                      else: "h-7.5 w-8 text-grey-600 hover:bg-grey-200 hover:text-grey-900"
                    ),
                    @header == [] && "float-right ml-4"
                  ]}
                  aria-label={gettext("close")}
                >
                  <FigmaIcon.figma_icon
                    name="close"
                    class={[if(@size == "large", do: "size-6", else: "size-4")]}
                  />
                </button>
              </div>
              <div id={"#{@id}-content"}>
                {render_slot(@inner_block)}
              </div>
            </.focus_wrap>
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true, doc: "the modal's id"
  attr :title, :string, required: true
  slot :inner_block, doc: "the description under the title"

  @doc "The title and description of a `large` modal, for its `header`."
  def modal_heading(assigns) do
    ~H"""
    <div class="flex flex-col gap-2">
      <h3 id={"#{@id}-title"} class="text-xl/[1.3] font-medium text-black">{@title}</h3>
      <p :if={@inner_block != []} id={"#{@id}-description"} class="text-base/[1.35] text-black">
        {render_slot(@inner_block)}
      </p>
    </div>
    """
  end

  attr :class, :any, default: "mt-6"
  slot :inner_block, required: true

  @doc "A modal's buttons, to the right and 8px apart. On a narrow screen they wrap, the main one on top."
  def modal_footer(assigns) do
    ~H"""
    <div class={["flex flex-wrap-reverse justify-end gap-2", @class]}>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  Renders a simple form.

  ## Examples

      <.simple_form for={@form} phx-change="validate" phx-submit="save">
        <.input field={@form[:email]} label="Email"/>
        <.input field={@form[:username]} label="Username" />
        <:actions>
          <.button>Save</.button>
        </:actions>
      </.simple_form>
  """
  attr :for, :any, required: true, doc: "the data structure for the form"

  attr :rest, :global,
    include: ~w(autocomplete name rel action enctype method novalidate target multipart),
    doc: "the arbitrary HTML attributes to apply to the form tag"

  slot :inner_block, required: true
  slot :actions, doc: "the slot for form actions, such as a submit button"

  def simple_form(assigns) do
    ~H"""
    <.form :let={f} for={@for} {@rest}>
      <div class="mt-10 space-y-8">
        {render_slot(@inner_block, f)}
        <div :for={action <- @actions} class="mt-2 flex items-center justify-between gap-6">
          {render_slot(action, f)}
        </div>
      </div>
    </.form>
    """
  end

  @doc """
  Renders a visually hidden live file input inside a drag-and-drop area.
  """
  attr :upload, :any, required: true
  attr :prompt, :string, required: true
  attr :class, :string, default: nil
  attr :content_class, :string, default: "text-center"
  attr :prompt_class, :string, default: nil
  attr :error_formatter, :any, default: nil
  attr :show_errors, :boolean, default: true
  attr :phx_change, :string, default: nil

  def file_upload(assigns) do
    ~H"""
    <label
      class={[
        "flex w-full cursor-pointer justify-center rounded-md border-2 border-dashed border-rust-700 px-6 py-8",
        @class
      ]}
      phx-drop-target={@upload.ref}
    >
      <div class={["text-sm text-rust-700", @content_class]}>
        <div :if={Enum.empty?(@upload.entries)} class={@prompt_class}>
          {@prompt}
        </div>

        <Phoenix.Component.live_file_input upload={@upload} class="sr-only" phx-change={@phx_change} />

        <div :if={!Enum.empty?(@upload.entries)}>
          <%= for entry <- @upload.entries do %>
            <p>{entry.client_name}</p>
            <p :for={error <- if(@show_errors, do: upload_errors(@upload, entry), else: [])}>
              {format_upload_error(error, @error_formatter)}
            </p>
          <% end %>
        </div>

        <p :for={error <- if(@show_errors, do: upload_errors(@upload), else: [])}>
          {format_upload_error(error, @error_formatter)}
        </p>
      </div>
    </label>
    """
  end

  defp format_upload_error(error, nil), do: to_string(error)
  defp format_upload_error(error, formatter), do: formatter.(error)

  @doc """
  Renders an editable control, or a value-preserving fallback, but never both.

  The essence of the component is a form control that presents as normal-looking
  content while its editability is conditional. When hidden, a carrier input is
  rendered automatically (from `field`, or `value` override) so the field's value
  still reaches the surrounding form. Both slots accept arbitrary markup so
  callers can use the native input type and form behavior they require.
  """
  attr :show, :boolean, default: true, doc: "whether to render the editable control"

  attr :field, FormField,
    default: nil,
    doc: "form field whose value must be submitted even while the control is hidden"

  attr :value, :any,
    default: nil,
    doc: "overrides the field's value in the carrier input"

  slot :input, required: true, doc: "the editable control"
  slot :fallback, doc: "the control shown while the editable control is hidden"

  def hidden_input(%{show: false} = assigns) do
    carrier_value =
      if assigns.field, do: assigns[:value] || assigns.field.value, else: assigns[:value]

    assigns =
      assign(assigns,
        carrier_name: assigns.field && assigns.field.name,
        carrier_value: carrier_value
      )

    ~H"""
    <input :if={@field} type="hidden" name={@carrier_name} value={@carrier_value} />
    {render_slot(@fallback)}
    """
  end

  def hidden_input(assigns) do
    ~H"""
    {render_slot(@input)}
    """
  end

  @doc """
  Classes that make an input read as normal text until interacted with.

  Pair with `readonly` toggling or transparent styling to implement
  inline-editable fields that blend into surrounding content. Add `truncate`
  via `extra` for single-line inputs; leave it off for multiline textareas.
  """
  @spec text_like_input_styles(extra :: [String.t()]) :: [String.t()]
  def text_like_input_styles(extra \\ []) do
    [
      "-ml-1 min-w-0 rounded border-none p-1 transition",
      "bg-transparent hover:bg-grey-200 focus:bg-grey-200 focus:ring-0"
      | extra
    ]
  end

  attr :id, :string, required: true
  attr :class, :any, default: nil
  slot :inner_block, required: true
  slot :trigger, required: true, doc: "the slot for the trigger element"

  def dropdown(assigns) do
    ~H"""
    <div class={["relative", @class]}>
      <button
        type="button"
        phx-click={
          JS.toggle(
            to: "#dropdown_menu_#{@id}",
            in:
              {"origin-top-right transition-[opacity,scale] duration-150 ease-out",
               "opacity-0 scale-95", "opacity-100 scale-100"},
            out: {"transition-opacity duration-150 ease-out", "opacity-100", "opacity-0"},
            display: "flex"
          )
        }
        id={"dropdown_button_#{@id}"}
        phx-click-away={hide("#dropdown_menu_#{@id}")}
        phx-window-keydown={hide("#dropdown_menu_#{@id}")}
        phx-key="Escape"
        class="inline-flex duration-75"
      >
        {render_slot(@trigger)}
      </button>
      <div
        id={"dropdown_menu_#{@id}"}
        style="display: none"
        class="absolute top-1 right-0 z-20 max-w-[calc(100vw-2rem)]"
      >
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  def avatar(assigns) do
    ~H"""
    <div class={["relative overflow-hidden rounded-full", @class]} {@rest}>
      {render_slot(@inner_block)}
    </div>
    """
  end

  @doc """
  An avatar's picture inside `avatar/1`.

  Once the picture's small copies exist (`Firmowid.Blobs.PictureVariants`), its
  placeholder shows blurred at once and the copy that fits `sizes` fades in over
  it when loaded (the `data-progressive` script in the root layout). Until then
  the original loads through its presigned URL.
  """
  attr :blob, Blob, required: true, doc: "the picture, with `:url` loaded"
  attr :sizes, :string, required: true, doc: "the displayed width, such as `32px`"
  attr :class, :any, default: nil, doc: "applied to the placeholder too, so it fits the same way"
  attr :alt, :string, default: ""
  attr :rest, :global

  def avatar_image(%{blob: %Blob{placeholder: nil}} = assigns) do
    ~H"""
    <img
      class={["aspect-square size-full rounded-full object-cover", @class]}
      src={@blob.url}
      alt={@alt}
      loading="lazy"
      decoding="async"
      {@rest}
    />
    """
  end

  def avatar_image(assigns) do
    assigns =
      assign(
        assigns,
        :srcset,
        Enum.map_join(PictureVariants.widths(), ", ", &"#{picture_path(assigns.blob, &1)} #{&1}w")
      )

    ~H"""
    <img
      src={@blob.placeholder}
      alt=""
      aria-hidden="true"
      class={[
        "avatar-placeholder absolute inset-0 aspect-square size-full rounded-full object-cover",
        @class
      ]}
    />
    <img
      data-progressive
      class={["relative aspect-square size-full rounded-full object-cover", @class]}
      src={avatar_src(@blob)}
      srcset={@srcset}
      sizes={@sizes}
      alt={@alt}
      loading="lazy"
      decoding="async"
      {@rest}
    />
    """
  end

  @doc "The URL of an avatar's smallest copy once it exists, else of the original."
  @spec avatar_src(Blob.t()) :: String.t()
  def avatar_src(%Blob{placeholder: nil} = blob), do: blob.url
  def avatar_src(%Blob{} = blob), do: picture_path(blob, hd(PictureVariants.widths()))

  defp picture_path(blob, width), do: ~p"/obrazy/#{blob.id}/#{width}"

  attr :class, :any, default: nil
  attr :bg_color, :string, default: "grey-100"
  attr :rest, :global
  slot :inner_block, required: false

  def avatar_fallback(assigns) do
    ~H"""
    <span
      class={[
        "flex size-full items-center justify-center rounded-full",
        @bg_color && "bg-#{@bg_color}",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </span>
    """
  end

  @doc """
  Renders a choice of one of a few options that shape the whole form, e.g. the invoice's type
  or a company and a person: the names side by side, the chosen one underlined.

  ## Examples

      <.radio_group field={@form[:type]} aria-label={gettext("Type")}>
        <:radio value="company" icon="company">Company</:radio>
        <:radio value="individual" icon="user">Private individual</:radio>
      </.radio_group>
  """
  attr :field, FormField, required: true

  variant :size, ~w(medium big), default: "medium"

  styles :size,
         [
           medium: "text-lg in-data-invoice-screen:leading-tight",
           big: "text-2xl in-data-invoice-screen:leading-tight"
         ],
         part: "option"

  styles :size, [medium: "size-5", big: "size-6"], part: "icon"

  attr :class, :any, default: nil
  attr :rest, :global, doc: "`aria-label` or `aria-labelledby` names the group"

  slot :radio, required: true do
    attr :value, :string, required: true
    attr :icon, :string, doc: "name of a `figma_icon` before the text"
  end

  def radio_group(assigns) do
    ~H"""
    <div
      role="radiogroup"
      data-size={@size}
      class={["fw-radio-group flex flex-wrap items-baseline gap-x-8 gap-y-2", @class]}
      {@rest}
    >
      <label :for={radio <- @radio} class="cursor-pointer">
        <input
          type="radio"
          name={@field.name}
          id={"#{@field.id}-#{radio.value}"}
          value={radio.value}
          checked={to_string(@field.value) == radio.value}
          class="peer sr-only"
        />
        <span class="fw-radio-group-option inline-flex items-center gap-2 border-b-2 border-transparent pb-1 font-medium text-grey-600 transition-colors duration-150 ease-out peer-checked:border-grey-900 peer-checked:text-black peer-focus-visible:outline-2 peer-focus-visible:outline-offset-4 peer-focus-visible:outline-(--focus-ring) peer-active:text-grey-900 hover:text-grey-800 peer-checked:hover:text-black">
          <FigmaIcon.figma_icon :if={radio[:icon]} name={radio.icon} class="fw-radio-group-icon" />
          {render_slot(radio)}
        </span>
      </label>
    </div>
    """
  end

  @doc """
  Renders a header with title.
  """
  attr :class, :any, default: nil

  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={[@actions != [] && "flex items-center justify-between gap-6", @class]}>
      <div>
        <h1 class="text-lg font-semibold text-grey-900 in-data-invoice-screen:leading-8">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="mt-2 text-sm text-grey-700 in-data-invoice-screen:leading-6">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex-none">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc """
  Renders a back navigation link: a disc with the label, or the smaller `quiet` one, a bare
  chevron over a page title.

  ## Examples

      <.back navigate={~p"/posts"} />
      <.back patch={~p"/faktury/kreator?krok=1"} icon_only />
      <.back navigate={~p"/faktury"} variant="quiet">Faktury</.back>
  """
  variant :variant, ~w(disc quiet), default: "disc"

  # The quiet link is 16px high, so its tap area grows past it: to 24px on wide screens and to
  # 44px on phones, mostly upwards, to stay off what is below.
  styles :variant,
    disc: "gap-2 text-sm",
    quiet:
      "relative gap-0.5 rounded-xs text-xs font-medium text-grey-700 transition-colors duration-100 ease-out hover:text-grey-900 after:absolute after:-inset-x-2 after:-top-6 after:-bottom-1 after:content-[''] md:after:-top-1"

  attr :navigate, :any, default: nil
  attr :patch, :any, default: nil
  attr :class, :any, default: nil
  attr :icon_only, :boolean, default: false
  attr :aria_label, :string, default: nil
  attr :rest, :global
  slot :inner_block

  def back(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      patch={@patch}
      aria-label={@icon_only && (@aria_label || gettext("Back"))}
      data-variant={@variant}
      class={["fw-back inline-flex items-center", @class]}
      {@rest}
    >
      <span
        :if={@variant == "disc"}
        class="inline-flex size-6 items-center justify-center rounded-full bg-black text-white"
      >
        <FigmaIcon.figma_icon name="chevron_left" class="size-4" />
      </span>
      <%!-- Pulled left, so that the chevron's stroke starts where the title does. --%>
      <FigmaIcon.figma_icon
        :if={@variant == "quiet"}
        name="chevron_left"
        class="-ml-0.5 size-3.5 text-black"
      />
      <.back_label :if={!@icon_only} blocks={@inner_block} />
    </.link>
    """
  end

  attr :blocks, :list, required: true

  defp back_label(assigns) do
    ~H"""
    <%= if @blocks == [] do %>
      {gettext("Back")}
    <% else %>
      {render_slot(@blocks)}
    <% end %>
    """
  end

  attr :id, :string, required: true
  attr :reference_id, :string, required: true
  attr :strategy, :string, default: "absolute", values: ["absolute", "fixed"]
  attr :class, :any, default: nil
  ## JS Commands
  attr :rest, :global

  attr :placement, :string,
    default: "bottom",
    values: [
      "top",
      "top-start",
      "top-end",
      "right",
      "right-start",
      "right-end",
      "bottom",
      "bottom-start",
      "bottom-end",
      "left",
      "left-start",
      "left-end"
    ]

  slot :inner_block, required: true

  def popover(assigns) do
    ~H"""
    <%!-- Phoenix's focus_wrap, with its two sentinels out of the tab order until the popover
         opens (the Popover hook flips them); otherwise a closed popover leaves two
         empty tab stops behind. --%>
    <div id={"#{@id}-focus-wrap"} phx-hook="Phoenix.FocusWrap">
      <div id={"#{@id}-focus-wrap-start"} tabindex="-1" aria-hidden="true"></div>
      <div
        class={[
          "pointer-events-auto absolute top-0 left-0 z-50 hidden w-max",
          popover_origin_styles(@placement),
          @class
        ]}
        role="dialog"
        phx-hook="Popover"
        phx-remove={hide_popover(@id)}
        phx-click-away={hide_popover(@id)}
        phx-window-keydown={hide_popover(@id)}
        phx-key="escape"
        id={@id}
        data-reference={@reference_id}
        data-placement={@placement}
        data-strategy={@strategy}
        {@rest}
      >
        {render_slot(@inner_block)}
      </div>
      <div id={"#{@id}-focus-wrap-end"} tabindex="-1" aria-hidden="true"></div>
    </div>
    """
  end

  @doc """
  Renders a toggle switch as the Figma "Toggle": a 49×26 grey-200 track with a 20px white knob
  3px in, filled with the side's colour when on; disabled, the track fades to 40% and the label
  turns grey-400.
  """

  attr :field, FormField, required: true
  attr :label, :string, default: nil
  attr :class, :any, default: nil
  attr :disabled, :boolean, default: false
  variant :color, ~w(rust teal black), default: "rust"
  attr :rest, :global

  slot :label_slot

  styles :color,
         [
           rust: "peer-checked:bg-rust-700",
           teal: "peer-checked:bg-teal-700",
           black: "peer-checked:bg-black"
         ],
         part: "track"

  def switch(assigns) do
    ~H"""
    <label
      data-color={@color}
      class={[
        "fw-switch group/switch inline-flex cursor-pointer items-center gap-2 has-[input:disabled]:cursor-not-allowed",
        @class
      ]}
    >
      <input
        type="hidden"
        name={@field.name}
        value="false"
        disabled={@disabled}
      />
      <input
        type="checkbox"
        name={@field.name}
        id={@field.id}
        checked={Form.normalize_value("checkbox", @field.value)}
        value="true"
        class="peer sr-only"
        disabled={@disabled}
        {@rest}
      />
      <div class="fw-switch-track relative h-6.5 w-12.25 shrink-0 rounded-full bg-grey-200 transition-colors duration-200 ease-out peer-disabled:opacity-40 after:absolute after:top-0.75 after:left-0.75 after:size-5 after:rounded-full after:bg-white after:transition-transform after:duration-200 after:ease-out after:content-[''] peer-checked:after:translate-x-5.75">
      </div>
      <span :if={@label} class="text-grey-900 group-has-[input:disabled]/switch:text-grey-400">
        {@label}
      </span>
      <%!-- hack: label_slot is a list of slots --%>
      <span
        :if={Enum.any?(@label_slot)}
        class="flex flex-row items-center text-grey-900 group-has-[input:disabled]/switch:text-grey-400"
      >
        {render_slot(@label_slot)}
      </span>
    </label>
    """
  end

  # Entrance from 95% and transparent, from the element's transform origin;
  # the exit only fades, shorter than the entrance (DESIGN.md "Motion").
  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 200,
      transition: {"transition-[opacity,scale] ease-out duration-200", "opacity-0 scale-95", "opacity-100 scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 150,
      transition: {"transition-opacity ease-out duration-150", "opacity-100", "opacity-0"}
    )
  end

  def show_modal(js \\ %JS{}, id) when is_binary(id) do
    js
    |> JS.show(to: "##{id}")
    |> JS.show(
      to: "##{id}-bg",
      time: 200,
      transition: {"transition-opacity ease-out duration-200", "opacity-0", "opacity-100"}
    )
    |> show("##{id}-container")
    |> JS.add_class("overflow-hidden", to: "body")
    |> JS.focus_first(to: "##{id}-content")
  end

  def hide_modal(js \\ %JS{}, id) do
    js
    |> JS.hide(
      to: "##{id}-bg",
      time: 150,
      transition: {"transition-opacity ease-out duration-150", "opacity-100", "opacity-0"}
    )
    |> hide("##{id}-container")
    |> JS.hide(to: "##{id}", time: 150, transition: {"block", "block", "hidden"})
    |> JS.remove_class("overflow-hidden", to: "body")
    |> JS.pop_focus()
  end

  # The side a popover unfolds from and folds back to: the corner at its trigger.
  defp popover_origin_styles("top-start"), do: "origin-bottom-left"
  defp popover_origin_styles("top-end"), do: "origin-bottom-right"
  defp popover_origin_styles("top"), do: "origin-bottom"
  defp popover_origin_styles("bottom-start"), do: "origin-top-left"
  defp popover_origin_styles("bottom-end"), do: "origin-top-right"
  defp popover_origin_styles("bottom"), do: "origin-top"
  defp popover_origin_styles("left" <> _), do: "origin-right"
  defp popover_origin_styles("right" <> _), do: "origin-left"

  def show_popover(js \\ %JS{}, id) do
    js
    |> JS.show(to: "##{id}")
    |> JS.dispatch("showPopover", to: "##{id}")
    |> JS.focus_first(to: "##{id}")
  end

  def hide_popover(js \\ %JS{}, id) do
    js
    # Dropdown exit (DESIGN.md, Motion): the entrance reversed in 100ms, towards the trigger.
    # JS.hide takes its transition classes off the element for good, so they must not repeat
    # the popover's own: without its `transition-[opacity,scale]`, reopening animates the position.
    |> JS.hide(
      to: "##{id}",
      transition:
        {"[transition:opacity_100ms_ease-out,scale_100ms_ease-out]!", "opacity-100 scale-100", "opacity-0 scale-95"},
      time: 100
    )
    |> JS.dispatch("hidePopover", to: "##{id}")
    |> JS.pop_focus()
  end

  @doc "Top-level navbar container. Pair with `navbar_logo/1`."
  attr :class, :any, default: nil
  attr :rest, :global

  slot :inner_block

  def navbar(assigns) do
    ~H"""
    <nav
      class={[
        "bg-black px-4 text-white select-none [--focus-ring:var(--color-white)] sm:px-6 lg:px-8",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </nav>
    """
  end

  @doc """
  Firmowid logo. Renders as `<.link>` when `navigate` is set, `<span>` otherwise.

  Uses conditional rendering (configuration) rather than composition because
  there are only two branches and they share the same styling. This is an
  intentional deviation from the "composition over configuration" guideline.
  """
  attr :navigate, :string, default: nil
  attr :class, :any, default: nil
  attr :rest, :global

  def navbar_logo(assigns) do
    ~H"""
    <%= if @navigate do %>
      <.link
        navigate={@navigate}
        class={[
          "inline-block font-logo text-xl font-extrabold tracking-wide text-grey-100",
          @class
        ]}
        {@rest}
      >
        Firmowid
      </.link>
    <% else %>
      <span
        class={[
          "inline-block font-logo text-xl font-extrabold tracking-wide text-grey-100",
          @class
        ]}
        {@rest}
      >
        Firmowid
      </span>
    <% end %>
    """
  end
end
