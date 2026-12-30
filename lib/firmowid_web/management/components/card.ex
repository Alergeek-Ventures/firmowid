defmodule FirmowidWeb.Management.Components.Card do
  @moduledoc "Management-specific card content: labelled user fields and inline edit actions."
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  attr :label, :string, required: true
  attr :for, :string, default: ""
  attr :class, :any, default: ""
  slot :inner_block

  def user_card_info(assigns) do
    ~H"""
    <div class={["space-y-1", @class]}>
      <label for={@for} class="block role-label">{@label}</label>
      <div class="flex items-center gap-2 role-body">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  @doc "A value the payout needs and nobody has entered."
  def missing_value(assigns) do
    ~H"""
    <span class="text-brick-700">{gettext("Missing")}</span>
    """
  end

  attr :editing, :boolean, required: true
  attr :form, :string, default: nil
  attr :toggle_event, :string, required: true
  attr :target, :any, default: nil
  attr :edit_label, :string, required: true

  def card_edit_actions(assigns) do
    ~H"""
    <%= if @editing do %>
      <.button
        form={@form}
        type="submit"
        variant="special"
        size="small"
        class="ml-2"
      >
        {gettext("Save")}
      </.button>
      <.button
        type="button"
        variant="ghost"
        size="small"
        phx-click={@toggle_event}
        phx-target={@target}
        aria-label={gettext("Cancel editing")}
      >
        <.icon name="hero-arrow-uturn-left-micro" class="size-4" />
      </.button>
    <% else %>
      <.button
        type="button"
        variant="ghost"
        size="small"
        phx-click={@toggle_event}
        phx-target={@target}
        aria-label={@edit_label}
      >
        <.icon name="hero-pencil-square" class="size-5" />
      </.button>
    <% end %>
    """
  end
end
