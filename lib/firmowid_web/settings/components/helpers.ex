defmodule FirmowidWeb.Settings.Components.Helpers do
  @moduledoc """
  Shared presentational helpers for settings components.
  """

  use FirmowidWeb, :html

  import FirmowidWeb.Settings.Components.EditButton

  alias Firmowid.TimeFormatter
  alias Phoenix.LiveView.Rendered

  @timezone "Europe/Warsaw"

  @doc """
  Converts a stored UTC datetime to the calendar date the settings area shows, in
  `Europe/Warsaw`.
  """
  @spec local_date(DateTime.t()) :: Date.t()
  def local_date(datetime), do: datetime |> DateTime.shift_zone!(@timezone) |> DateTime.to_date()

  @doc "Renders a settings section with its title and, when given an `action`, its edit button."
  @spec settings_section(map()) :: Rendered.t()
  attr :title, :string, required: true
  attr :action, :any, default: nil
  attr :action_label, :string, default: nil
  attr :class, :any, default: nil
  slot :inner_block, required: true

  def settings_section(assigns) do
    ~H"""
    <section class={["space-y-4", @class]}>
      <div class="flex min-h-8 items-center gap-1">
        <h2 class="role-section">
          {@title}
        </h2>

        <span
          :if={@action}
          id={"settings-#{@action}-tooltip"}
          phx-hook="Tippy"
          data-tippy-content={@action_label || gettext("Edit %{section}", section: @title)}
          data-tippy-delay="100"
          data-tippy-theme="small"
        >
          <.edit_button
            type="button"
            phx-click={@action}
            aria-label={@action_label || gettext("Edit %{section}", section: @title)}
          />
        </span>
      </div>

      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc "Renders a read-only value of a settings section."
  @spec detail_row(map()) :: Rendered.t()
  attr :label, :string, required: true
  slot :inner_block, required: true

  def detail_row(assigns) do
    ~H"""
    <.settings_display_field label={@label} class="justify-center" value_class="break-words">
      {render_slot(@inner_block)}
    </.settings_display_field>
    """
  end

  @doc "Renders a form input with its label to the left."
  @spec row_input(map()) :: Rendered.t()
  attr :field, :map, required: true
  attr :label, :string, required: true
  attr :type, :string, required: true
  attr :label_class, :string, default: nil

  def row_input(assigns) do
    ~H"""
    <.settings_field label={@label} layout={:row} for={@field.id} label_class={@label_class}>
      <.input field={@field} type={@type} input_class="w-full" />
    </.settings_field>
    """
  end

  @doc """
  Renders the simulated numbers of the next invoices, as
  `Firmowid.Invoicing.upcoming_sales_invoice_numbers/4` gives them, a month in a line. In a wide
  `numbers` container it takes three columns of its parent's grid instead, whose header names the
  months. The first number stands out: it is the one the next invoice gets.
  """
  @spec upcoming_numbers(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :months, :list, required: true

  def upcoming_numbers(assigns) do
    ~H"""
    <dl
      id={@id}
      class="grid grid-cols-[auto_auto_auto] justify-start gap-x-4 gap-y-1 text-sm @3xl/numbers:col-span-3 @3xl/numbers:grid-cols-subgrid @3xl/numbers:justify-stretch @3xl/numbers:gap-x-6"
    >
      <div
        :for={{{date, numbers}, row} <- Enum.with_index(@months)}
        class="col-span-3 grid grid-cols-subgrid @3xl/numbers:col-span-1 @3xl/numbers:grid-cols-1 @3xl/numbers:gap-y-1"
      >
        <dt class="role-secondary @3xl/numbers:sr-only">{month_label(date, "LLL y")}</dt>
        <dd
          :for={{number, index} <- Enum.with_index(numbers)}
          class={[
            "break-all",
            if(row == 0 and index == 0, do: "font-medium text-grey-900", else: "text-grey-700")
          ]}
        >
          {number}
        </dd>
      </div>
    </dl>
    """
  end

  @doc "Names a month in the user's language: Styczeń 2027 for `LLLL y`, Sty 2027 for `LLL y`."
  @spec month_label(Date.t(), String.t()) :: String.t()
  def month_label(date, format), do: date |> TimeFormatter.format_date(format) |> String.capitalize()

  @doc "Shows a missing value as a dash."
  @spec present(term()) :: String.t()
  def present(nil), do: "—"
  def present(""), do: "—"
  def present(value), do: to_string(value)

  @doc "Returns the uppercase first letter of a name, for an avatar without a picture."
  @spec initial(term()) :: String.t()
  def initial(name) do
    name
    |> to_string()
    |> String.slice(0, 1)
    |> String.upcase()
  end

  @doc """
  Renders a settings form field.

  With `:stacked` (default), the label is shown above the control.
  With `:row`, the label is shown to the left — matching `settings_display_field`.

  Pass `:for` with the control's `id` so clicking the label focuses the input.
  """
  @spec settings_field(map()) :: Rendered.t()
  attr :label, :string, required: true
  attr :class, :any, default: nil
  attr :label_class, :any, default: nil
  attr :block_class, :any, default: nil
  attr :for, :any, default: nil
  attr :layout, :atom, default: :stacked, values: [:stacked, :row]
  slot :inner_block, required: true

  def settings_field(%{layout: :row} = assigns) do
    ~H"""
    <div class={["grid grid-cols-2 items-center gap-x-5", @class]}>
      <label for={@for} class={["text-right role-label max-md:font-normal", @label_class]}>
        {@label}
      </label>
      <div class={["min-w-0", @block_class]}>{render_slot(@inner_block)}</div>
    </div>
    """
  end

  def settings_field(assigns) do
    ~H"""
    <label for={@for} class={["flex flex-col gap-1", @class]}>
      <span class={["role-label max-md:font-normal", @label_class]}>{@label}</span>
      {render_slot(@inner_block)}
    </label>
    """
  end

  @doc """
  Renders a read-only settings value with the label next to the displayed content.

  `label` defaults to an empty string so content-only rows (for example action
  buttons) keep alignment with the value column of sibling rows.
  """
  @spec settings_display_field(map()) :: Rendered.t()
  attr :label, :string, default: ""
  attr :class, :any, default: nil
  attr :label_class, :any, default: nil
  attr :value_class, :any, default: nil
  slot :inner_block, required: true

  def settings_display_field(assigns) do
    ~H"""
    <div class={["grid grid-cols-2 items-baseline gap-x-5", @class]}>
      <div class={["text-right role-label max-md:font-normal", @label_class]}>
        {@label}
      </div>
      <div class={["role-body text-grey-900", @value_class]}>
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end
end
