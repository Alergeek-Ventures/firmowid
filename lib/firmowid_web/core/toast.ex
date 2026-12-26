defmodule FirmowidWeb.Core.Toast do
  @moduledoc """
  Toast styling, content and copy for `LiveToast.toast_group/1`.
  """

  use Phoenix.Component
  use Gettext, backend: Firmowid.Gettext

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Phoenix.LiveView.JS
  alias Phoenix.LiveView.Rendered

  @doc """
  Generates CSS classes for flash/toast messages based on the assigns.

  Every toast has one layout: 16px of padding around lines of 20px, with the icon
  and the close button on the first of them, so a one-line toast is 52px tall.
  LiveToast's own close button is hidden: `toast_content/1` renders ours.
  """
  def toast_class_fn(assigns) do
    [
      # base classes
      "group/toast z-100 pointer-events-auto relative w-full items-start gap-3 origin-center overflow-hidden rounded-sm border border-grey-700/10 p-4 shadow-small col-start-1 col-end-1 row-start-1 row-end-2",
      "[&>button:not([data-part])]:hidden",
      # keep compositing stable while live_toast animates transform/opacity
      "will-change-transform backface-hidden",
      # used to hide the disconnected flashes
      if(assigns[:rest][:hidden] == true, do: "hidden", else: "flex"),
      # override styles per severity
      assigns[:kind] == :success && "bg-moss-200 text-moss-700",
      assigns[:kind] == :info && "bg-white text-black",
      assigns[:kind] == :error && "!text-brick-700 !bg-brick-200"
    ]
  end

  @doc """
  Keeps toasts above every other layer, including modals, the assistant and the
  cookie banner, and 384px wide (the group's 16px padding on either side).
  """
  def group_class_fn(assigns) do
    classes =
      assigns
      |> LiveToast.group_class_fn()
      |> List.wrap()
      |> Enum.map(fn
        class when is_binary(class) -> String.replace(class, "md:max-w-[420px]", "md:max-w-104")
        class -> class
      end)

    [classes, "z-110!"]
  end

  @doc """
  Renders toast content: the icon of its kind, the message under an optional title,
  an optional action and the close button.

  The action stays on the line of a short message and drops under a longer one.
  LiveToast titles a flash with its capitalised kind, such as "Error": the icon and the colour
  already say that, so a flash shows only its message, as every other toast.
  An action is offered only when there is something to do with the message, such as
  `undo_action/1` after a step that can be undone.

  A notice placed in a page passes its own `close`, a function like `action`, or `nil` for none.
  """
  @spec toast_content(map()) :: Rendered.t()
  def toast_content(assigns) do
    flash? = Phoenix.Flash.get(assigns.flash, assigns.kind) != nil

    assigns =
      assign(assigns,
        flash?: flash?,
        title: if(flash?, do: nil, else: assigns.title),
        close: Map.get(assigns, :close, &close_button/1),
        # Info's icon is grey; every other one takes the colour of its text.
        icon_class: if(assigns.kind == :info, do: "text-grey-700")
      )

    ~H"""
    <span class={["flex h-5 shrink-0 items-center", @icon_class]} aria-hidden="true">
      <%= if @icon do %>
        {@icon.(assigns)}
      <% else %>
        <.kind_icon kind={@kind} />
      <% end %>
    </span>
    <span class="flex min-w-0 grow flex-wrap items-baseline gap-x-3 gap-y-1">
      <span class="flex max-w-full grow flex-col gap-1 text-sm in-data-invoice-screen:leading-5">
        <span :if={@title} data-part="title" class="font-medium">{@title}</span>
        <span data-part="body" class="wrap-break-word">{@body}</span>
      </span>
      {@action && @action.(assigns)}
    </span>
    {@close && @close.(assigns)}
    """
  end

  defp close_button(assigns) do
    ~H"""
    <.button
      type="button"
      variant="unstyled"
      data-part="close"
      aria-label={gettext("Close")}
      phx-click={
        if @flash?,
          do:
            JS.dispatch("flash-leave", to: "##{@id}")
            |> JS.push("lv:clear-flash", value: %{key: @kind}),
          else: LiveToast.dismiss()
      }
      class="relative flex size-5 shrink-0 cursor-pointer items-center justify-center rounded-sm after:absolute after:-inset-3 after:content-['']"
    >
      <Lucideicons.x class="size-4" aria-hidden="true" />
    </.button>
    """
  end

  @doc """
  The action of a toast after a step that can be undone: "Undo" with the return
  arrow.
  """
  attr :on_click, JS,
    required: true,
    doc: "undoes the step; the toast closes on its own"

  @spec undo_action(map()) :: Rendered.t()
  def undo_action(assigns) do
    ~H"""
    <.button
      type="button"
      variant="unstyled"
      data-part="action"
      phx-click={@on_click |> LiveToast.dismiss()}
      class="inline-flex shrink-0 cursor-pointer items-center gap-1 text-sm font-medium text-grey-700 group-data-[kind=error]/toast:text-brick-700 hover:text-grey-900 group-data-[kind=error]/toast:hover:text-brick-800 in-data-invoice-screen:leading-4.5"
    >
      {gettext("Undo")}
      <svg
        class="size-4"
        viewBox="0 0 16 16"
        fill="none"
        stroke="currentColor"
        stroke-width="1.33"
        stroke-linecap="round"
        stroke-linejoin="round"
        aria-hidden="true"
      >
        <path d="M6 9.333 3.333 6.667 6 4" />
        <path d="M3.333 6.667h7.334a2.667 2.667 0 0 1 0 5.333H10" />
      </svg>
    </.button>
    """
  end

  @doc """
  The action of a toast that leads to another page: a link with a chevron, as
  Figma's small text link. It says "View" when it opens what the toast reports.
  """
  attr :navigate, :string, required: true

  attr :label, :string,
    default: nil,
    doc: "for a link that leads elsewhere, such as the next step"

  @spec view_action(map()) :: Rendered.t()
  def view_action(assigns) do
    ~H"""
    <.link kind="text" size="small" navigate={@navigate} data-part="action" class="shrink-0">
      {@label || gettext("View")}<Lucideicons.chevron_right aria-hidden="true" />
    </.link>
    """
  end

  attr :kind, :atom, required: true

  # Lucide's icons, but for info and the undo arrow, drawn on the design's own
  # 16px grid.
  defp kind_icon(%{kind: :success} = assigns), do: ~H'<Lucideicons.circle_check_big class="size-4" />'

  defp kind_icon(%{kind: :error} = assigns), do: ~H'<Lucideicons.circle_alert class="size-4" />'

  defp kind_icon(assigns) do
    ~H"""
    <svg
      class="size-4"
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      stroke-width="1.33"
      stroke-linecap="round"
      stroke-linejoin="round"
    >
      <circle cx="8" cy="8" r="6" />
      <path d="M8 10.4V8M8 5.6h.006" />
    </svg>
    """
  end

  @doc """
  A lost-connection notice in the layout of the other toasts, without a close button:
  it goes when the connection is back. LiveToast puts it inside a paragraph, which is why
  `toast_content/1` is built of spans.
  """
  @spec connection_notice(map()) :: Rendered.t()
  def connection_notice(assigns) do
    ~H"""
    <span class="flex items-start gap-3">
      <.toast_content
        id={@id}
        kind={@kind}
        title={@heading}
        body={@body}
        icon={nil}
        flash={%{}}
        action={nil}
        close={nil}
      />
    </span>
    """
  end

  @doc """
  Returns translated copy for LiveToast's lost-connection notices.
  `connection_notice/1` renders the `heading`; LiveToast would render a `title` itself.

  LiveToast translates its own copy only through a separate `live_toast` Gettext domain that
  our extraction and Accent catalog do not cover.
  """
  @spec connection_notifications() :: map()
  def connection_notifications do
    %{
      client_error: %{
        title: nil,
        heading: gettext("We can't find the internet"),
        body: gettext("Attempting to reconnect.")
      },
      server_error: %{
        title: nil,
        heading: gettext("Something went wrong"),
        body: gettext("Hang in there while we get back on track.")
      }
    }
  end
end
