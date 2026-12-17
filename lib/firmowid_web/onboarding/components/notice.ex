defmodule FirmowidWeb.Onboarding.Components.Notice do
  @moduledoc """
  A message that stays in the sign-up form, between its fields (Figma "Toast" in the form). It
  looks as the app's toasts (`FirmowidWeb.Core.Toast`), whose container classes and content it
  reuses, but sits in the page instead of floating over it.

  The caller keeps it in a live region that is already on the page, so a screen reader announces
  the message when it appears.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Core.Toast
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders the notice. A notice with an action has no close button, as in the toast; one with
  neither an action nor a `dismiss` event cannot be closed.
  """
  @spec notice(map()) :: Rendered.t()
  attr :id, :string, required: true
  attr :kind, :atom, required: true, values: [:success, :notice, :error, :info]
  attr :title, :string, default: nil
  attr :body, :any, required: true, doc: "text, or markup with a link in it"
  attr :dismiss, :string, default: nil, doc: "the event that closes the notice"
  attr :action_label, :string, default: nil
  attr :action_event, :string, default: nil

  attr :on_white, :boolean,
    default: false,
    doc: "an info notice inside a white frame keeps the grey of the toast; on the grey page it is white"

  def notice(assigns) do
    assigns = assign(assigns, :close_label, gettext("Close"))

    ~H"""
    <div
      id={@id}
      data-kind={@kind}
      class={
        [
          "z-0! items-start!",
          notice_styles(@kind),
          (@kind == :info and not @on_white) && "bg-white!",
          # The icon stands on the first line, whatever the number of lines (a title sets its own).
          is_nil(@title) && "[&>span:first-child]:pt-[1.5px]"
        ]
      }
    >
      <Toast.toast_content
        id={@id}
        kind={@kind}
        title={@title}
        body={@body}
        icon={nil}
        flash={%{}}
        action={action(assigns)}
      />
    </div>
    """
  end

  # The toast's own container classes; the notice sits in the page, so it takes no layer of its own.
  defp notice_styles(kind), do: Toast.toast_class_fn(%{kind: kind, rest: %{}})

  defp action(%{action_label: label, action_event: event}) when is_binary(label) do
    fn _toast -> action_button(%{label: label, event: event}) end
  end

  defp action(%{dismiss: event, close_label: label}) when is_binary(event) do
    fn _toast -> close_button(%{label: label, event: event}) end
  end

  defp action(_assigns), do: fn _toast -> nil end

  attr :label, :string, required: true
  attr :event, :string, required: true

  defp action_button(assigns) do
    ~H"""
    <.button
      variant="unstyled"
      type="button"
      phx-click={@event}
      data-part="action"
      class="inline-flex shrink-0 cursor-pointer items-center rounded-sm text-sm/4.5 font-medium text-grey-700 transition-colors duration-100 ease-out hover:text-grey-900 max-md:min-h-12 max-md:px-2"
    >
      {@label}
    </.button>
    """
  end

  attr :label, :string, required: true
  attr :event, :string, required: true

  defp close_button(assigns) do
    ~H"""
    <.button
      variant="unstyled"
      type="button"
      phx-click={@event}
      data-part="close"
      aria-label={@label}
      class="relative flex size-5 shrink-0 cursor-pointer items-center justify-center rounded-sm after:absolute after:-inset-3.5 after:content-[''] md:after:hidden"
    >
      <Lucideicons.x class="size-4" aria-hidden="true" />
    </.button>
    """
  end
end
