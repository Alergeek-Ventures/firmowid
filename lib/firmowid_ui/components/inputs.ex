defmodule FirmowidUI.Components.Inputs do
  @moduledoc "Shared form inputs, labels, validation messages and icons."

  use FirmowidUI, :html

  alias Phoenix.HTML.Form
  alias Phoenix.HTML.FormField
  alias Phoenix.LiveView.Rendered

  @doc "Renders an input with label and error messages, optionally from a form field."
  @spec input(map()) :: Rendered.t()
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               range search select tel text textarea time url week hidden radio)

  attr :field, FormField, doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []
  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Form.options_for_select/2"

  attr :selected_labels, :map,
    default: %{},
    doc: "alternate labels keyed by select option value"

  attr :input_class, :any, default: nil, doc: "the class to apply to the input tag"
  attr :container_class, :string, default: nil, doc: "the class to apply to the container div"

  attr :is_tooltip, :boolean, default: false

  attr :show_error, :boolean,
    default: true,
    doc:
      "when set to false, error messages will not be displayed, but the input will still be marked as invalid (useful for custom error message)"

  attr :invalid, :boolean,
    default: false,
    doc: "marks a select invalid when its message shows although the field alone would not, as for a choice nobody made"

  attr :reserve_error, :boolean,
    default: false,
    doc: "keeps one line for the error of a text field or textarea (`error_slot/1`), so that showing it moves little"

  attr :rest, :global, include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  slot :label_slot

  def input(%{field: %FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "hidden"} = assigns) do
    ~H"""
    <input
      type="hidden"
      name={@name}
      id={@id}
      value={Form.normalize_value(@type, @value)}
      {@rest}
    />
    """
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div>
      <label
        phx-disable-with=""
        class={[
          "relative flex cursor-pointer items-center font-normal text-grey-700 has-disabled:cursor-default has-disabled:opacity-50",
          @rest[:class]
        ]}
      >
        <input type="hidden" name={@name} value="false" disabled={@rest[:disabled]} />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          phx-disable-with=""
          checked={@checked}
          disabled={@rest[:disabled]}
          class="size-4 rounded-sm border border-grey-700 text-grey-700 focus:ring-0 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring)"
          {@rest}
        />
        <span class="ml-1 text-sm text-grey-700">{@label}</span>
      </label>
      <.error :for={msg <- @errors} :if={@show_error}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class={@container_class}>
      <.label :if={@label} for={@id} class="mb-2">{@label}</.label>
      <div class="relative">
        <select
          id={@id}
          name={@name}
          phx-hook={@selected_labels != %{} && "SelectLabelOverride"}
          data-prompt={@prompt}
          data-selected-labels={Jason.encode!(@selected_labels)}
          aria-invalid={to_string(@invalid or not Enum.empty?(@errors))}
          class={[
            "peer w-full rounded-lg border border-grey-200 bg-grey-50 bg-none px-3 py-1.5 pr-10 text-base/tight focus:border-grey-700 focus:ring-0 aria-invalid:border-brick-700",
            if(@selected_labels != %{},
              do: "text-transparent",
              else: if(@prompt && @value in [nil, ""], do: "text-grey-300", else: "text-grey-900")
            ),
            @input_class,
            @rest[:class]
          ]}
          {@rest}
        >
          <option :if={@prompt} value="" disabled selected={@value in [nil, ""]} hidden>
            {@prompt}
          </option>
          {Form.options_for_select(@options, @value)}
        </select>
        <span
          :if={@selected_labels != %{}}
          aria-hidden="true"
          data-select-label-override
          class={[
            "pointer-events-none absolute top-1/2 left-3 -translate-y-1/2 text-base in-data-invoice-screen:leading-tight",
            if(@value in [nil, ""], do: "text-grey-300", else: "text-grey-900")
          ]}
        >
          {if(@value in [nil, ""],
            do: @prompt,
            else: Map.get(@selected_labels, @value, selected_option_label(@options, @value))
          )}
        </span>
        <FirmowidUI.Components.FigmaIcon.figma_icon
          name="chevron_down"
          class="pointer-events-none absolute top-1/2 right-3 size-4 -translate-y-1/2 text-grey-700 peer-disabled:text-grey-300"
        />
      </div>
      <.error :for={msg <- @errors} :if={@show_error} is_tooltip={@is_tooltip} target={@id}>
        {msg}
      </.error>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class={@rest[:class]}>
      <.label :if={@label} for={@id} class="mb-2">{@label}</.label>
      <textarea
        id={@id}
        name={@name}
        class={[
          "min-h-12 w-full resize-none rounded-lg border border-grey-200 bg-white px-3 py-1.5 leading-tight text-grey-900 placeholder:text-grey-500 focus:border-grey-700 focus:ring-0 aria-invalid:border-brick-700",
          @input_class
        ]}
        aria-invalid={to_string(not Enum.empty?(@errors))}
        {@rest}
      ><%= Form.normalize_value("textarea", @value) %></textarea>
      <.error_slot :if={@reserve_error} errors={@errors} />
      <.error
        :for={msg <- @errors}
        :if={@show_error and not @reserve_error}
        is_tooltip={@is_tooltip}
        target={@id}
      >
        {msg}
      </.error>
    </div>
    """
  end

  def input(assigns) do
    ~H"""
    <div class={@rest[:class]}>
      <.label :if={@label || Enum.any?(@label_slot)} for={@id} class={["mb-2", @rest[:class]]}>
        {if Enum.any?(@label_slot), do: render_slot(@label_slot), else: @label}
      </.label>
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Form.normalize_value(@type, @value)}
        aria-invalid={to_string(not Enum.empty?(@errors))}
        class={[
          "w-full rounded-lg border border-grey-200 bg-white px-3 py-1.5 leading-tight text-grey-900 placeholder:text-grey-500 focus:border-grey-700 focus:ring-0 aria-invalid:border-brick-700",
          @type == "number" &&
            "[appearance:textfield] [&::-webkit-inner-spin-button]:appearance-none [&::-webkit-outer-spin-button]:appearance-none",
          @input_class
        ]}
        {@rest}
      />
      <.error_slot :if={@reserve_error} errors={@errors} />
      <.error
        :for={msg <- @errors}
        :if={@show_error and not @reserve_error}
        is_tooltip={@is_tooltip}
        target={@id}
      >
        {msg}
      </.error>
    </div>
    """
  end

  defp selected_option_label(options, value) do
    Enum.find_value(options, fn
      {label, ^value} -> label
      option when option == value -> option
      _option -> nil
    end)
  end

  @doc "Renders a label."
  @spec label(map()) :: Rendered.t()
  attr :for, :string, default: nil
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def label(assigns) do
    ~H"""
    <label for={@for} class={["block text-sm text-grey-900 in-data-invoice-screen:leading-6", @class]}>
      {render_slot(@inner_block)}
    </label>
    """
  end

  @doc "Generates a generic error message."
  @spec error(map()) :: Rendered.t()
  attr :target, :string, default: nil, doc: "ID of an element that error will bind to"
  attr :is_tooltip, :boolean, default: false

  attr :class, :any,
    default: "mbs-1",
    doc: "the distance above; a message that is not under a field sets its own"

  slot :inner_block, required: true

  def error(%{is_tooltip: true} = assigns) do
    ~H"""
    <div
      :if={@target}
      id={"error_msg_#{@target}"}
      phx-hook="FloatingUIError"
      data-for={@target}
      class="absolute top-0 left-0 z-10 flex items-center justify-center rounded bg-brick-700 px-4 py-3 text-sm font-normal text-brick-100 shadow-[0_2px_8px_rgba(0,0,0,0.15)]"
    >
      <div class="flex items-center gap-2">
        <.icon name="hero-information-circle" class="mt-0.5 size-5 flex-none" />
        {render_slot(@inner_block)}
      </div>

      <div
        id={"arrow_#{@target}"}
        class="absolute bottom-[-5px] left-1/2 size-2.5 -translate-x-1/2 rotate-45 bg-brick-700"
      >
      </div>
    </div>
    """
  end

  def error(assigns) do
    ~H"""
    <.error_line class={["text-sm in-data-invoice-screen:leading-5", @class]}>
      {render_slot(@inner_block)}
    </.error_line>
    """
  end

  attr :class, :any, default: nil
  slot :inner_block, required: true

  # A field's error as it shows under the field, with the icon of the Error toast centred on the
  # first line of the text, whatever the line height.
  defp error_line(assigns) do
    ~H"""
    <p data-field-error class={["flex gap-1.5 text-brick-600", @class]}>
      <span class="flex h-lh shrink-0 items-center">
        <Lucideicons.circle_alert class="size-4" aria-hidden="true" />
      </span>
      <span class="min-w-0">{render_slot(@inner_block)}</span>
    </p>
    """
  end

  @doc """
  Renders a field's first error in room that is kept for it under the field, so that an
  error coming and going moves the rest of the form little or not at all. A shown error keeps
  12px below itself, so what follows moves down when the room is smaller than that. Without
  an error it shows the inner block.
  """
  @spec error_slot(map()) :: Rendered.t()
  attr :field, FormField, doc: "the field, when its input has `show_error={false}`"
  attr :errors, :list, default: [], doc: "translated messages, without a field"

  attr :class, :any,
    default: "min-h-6 pbs-1",
    doc: "the room kept and the gap above, one line by default"

  slot :inner_block

  def error_slot(%{field: %FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, errors: Enum.map(errors, &translate_error/1))
    |> error_slot()
  end

  def error_slot(assigns) do
    ~H"""
    <div class={["text-sm in-data-invoice-screen:leading-5", @errors != [] && "pbe-3", @class]}>
      <.error_line :if={@errors != []}>{hd(@errors)}</.error_line>
      {if @errors == [], do: render_slot(@inner_block)}
    </div>
    """
  end

  @doc "Renders a Heroicon using its bundled CSS class."
  @spec icon(map()) :: Rendered.t()
  attr :name, :string, required: true
  attr :class, :any, default: nil

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  @doc """
  Translates a validation error message.

  Messages are English msgids in the `default` Gettext domain: Ecto, Ash and the
  domain layer produce them (`gettext_noop` where they are built at compile time).
  A message without a translation is shown as is.
  """
  @spec translate_error({String.t(), keyword()}) :: String.t()
  def translate_error({msg, opts}), do: localize_common_error(msg, opts)

  defp localize_common_error("is required", opts), do: gettext("is required", opts)
  defp localize_common_error("must be present", opts), do: gettext("must be present", opts)
  defp localize_common_error("can't be blank", opts), do: gettext("can't be blank", opts)
  defp localize_common_error("is invalid", opts), do: gettext("is invalid", opts)
  defp localize_common_error("has invalid format", opts), do: gettext("has invalid format", opts)

  defp localize_common_error("has already been taken", opts), do: gettext("has already been taken", opts)

  defp localize_common_error("must be accepted", opts), do: gettext("must be accepted", opts)

  defp localize_common_error("does not match confirmation", opts), do: gettext("does not match confirmation", opts)

  defp localize_common_error("is reserved", opts), do: gettext("is reserved", opts)

  defp localize_common_error("has an invalid entry", opts), do: gettext("has an invalid entry", opts)

  defp localize_common_error("is still associated with this entry", opts),
    do: gettext("is still associated with this entry", opts)

  defp localize_common_error("are still associated with this entry", opts),
    do: gettext("are still associated with this entry", opts)

  defp localize_common_error("should be %{count} character(s)", opts),
    do: gettext("should be %{count} character(s)", opts)

  defp localize_common_error("should be at least %{count} character(s)", opts),
    do: gettext("should be at least %{count} character(s)", opts)

  defp localize_common_error("should be at most %{count} character(s)", opts),
    do: gettext("should be at most %{count} character(s)", opts)

  defp localize_common_error("should be %{count} byte(s)", opts), do: gettext("should be %{count} byte(s)", opts)

  defp localize_common_error("should be at least %{count} byte(s)", opts),
    do: gettext("should be at least %{count} byte(s)", opts)

  defp localize_common_error("should be at most %{count} byte(s)", opts),
    do: gettext("should be at most %{count} byte(s)", opts)

  defp localize_common_error("should have %{count} item(s)", opts), do: gettext("should have %{count} item(s)", opts)

  defp localize_common_error("should have at least %{count} item(s)", opts),
    do: gettext("should have at least %{count} item(s)", opts)

  defp localize_common_error("should have at most %{count} item(s)", opts),
    do: gettext("should have at most %{count} item(s)", opts)

  defp localize_common_error("must be less than %{number}", opts), do: gettext("must be less than %{number}", opts)

  defp localize_common_error("must be greater than %{number}", opts), do: gettext("must be greater than %{number}", opts)

  defp localize_common_error("must be less than or equal to %{number}", opts),
    do: gettext("must be less than or equal to %{number}", opts)

  defp localize_common_error("must be greater than or equal to %{number}", opts),
    do: gettext("must be greater than or equal to %{number}", opts)

  defp localize_common_error("must be equal to %{number}", opts), do: gettext("must be equal to %{number}", opts)

  defp localize_common_error("length must be greater than or equal to %{min}", opts),
    do: gettext("length must be greater than or equal to %{min}", opts)

  defp localize_common_error("length must be less than or equal to %{max}", opts),
    do: gettext("length must be less than or equal to %{max}", opts)

  defp localize_common_error("must match the pattern %{regex}", opts),
    do: gettext("must match the pattern %{regex}", opts)

  defp localize_common_error(message, opts) when is_binary(message) do
    cond do
      match = Regex.run(~r/^length must be greater than or equal to (\d+)$/, message) ->
        gettext("length must be greater than or equal to %{min}", min: Enum.at(match, 1))

      match = Regex.run(~r/^length must be less than or equal to (\d+)$/, message) ->
        gettext("length must be less than or equal to %{max}", max: Enum.at(match, 1))

      true ->
        Gettext.gettext(Firmowid.Gettext, message, opts)
    end
  end

  @doc "Translates the errors for a field from a keyword list of errors."
  @spec translate_errors(keyword(), atom()) :: [String.t()]
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
