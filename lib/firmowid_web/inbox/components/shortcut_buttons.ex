defmodule FirmowidWeb.Inbox.Components.ShortcutButtons do
  @moduledoc "The actions the organization does most often, under its queue."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidUI.Utilities.ButtonStyles, only: [phone_size_styles: 0]
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Infrastructure.Components.UploadBadge

  @doc """
  The actions the organization does most often, as small outlined buttons
  with an icon and the action's name. A button opens its page; the upload
  button opens the file picker and sends the chosen files at once.
  """
  attr :shortcuts, :list, required: true, doc: "from `FirmowidWeb.Inbox.Utilities.Shortcuts`"

  attr :upload, :any,
    required: true,
    doc: "the cost invoice upload, or nil for a member who may not add them"

  attr :uploading, :integer, default: 0, doc: "files of the upload still being sent"
  attr :processing, :integer, default: 0, doc: "cost invoice files still being read"

  def shortcut_buttons(assigns) do
    ~H"""
    <section id="inbox-shortcuts" class="flex flex-col gap-3 max-md:gap-2">
      <div class="flex items-baseline gap-3">
        <h2 class="role-caps">
          {gettext("Shortcuts")}
        </h2>
        <p class="truncate text-sm role-secondary max-md:hidden">
          {gettext("What your company does most often.")}
        </p>
      </div>
      <%!-- On phones one row that scrolls sideways, from edge to edge. The scroller clips,
           so its top padding leaves room for the upload badge above the first row. --%>
      <ul class="flex flex-wrap gap-2 max-md:-mx-4 max-md:-mt-3 max-md:scrollbar-none max-md:flex-nowrap max-md:overflow-x-auto max-md:px-4 max-md:pt-3">
        <li :for={shortcut <- @shortcuts} class="shrink-0">
          <%!-- The badge reaches 10px past the control and the gap is 8px: while it shows,
               the control moves its neighbour away. --%>
          <form
            :if={shortcut.target == :upload}
            id="inbox-upload-form"
            class="relative flex [--upload-badge-border:var(--color-grey-200)] has-data-upload-badge:me-1.25 motion-safe:transition-[margin-inline-end] motion-safe:duration-200"
            phx-change="upload"
            phx-submit="upload"
          >
            <.button
              as="label"
              id={"inbox-shortcut-#{shortcut.id}"}
              size="small"
              variant="outline"
              class={[
                "relative has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-(--focus-ring)",
                phone_size_styles()
              ]}
            >
              <.live_file_input upload={@upload} class="sr-only" />
              <Lucideicons.render! name={shortcut.icon} aria-hidden="true" />{shortcut.label}
            </.button>
            <UploadBadge.upload_badge
              id="inbox-upload-count-indicator"
              uploading={@uploading}
              processing={@processing}
            />
          </form>
          <.link
            :if={shortcut.target != :upload}
            kind="button"
            id={"inbox-shortcut-#{shortcut.id}"}
            navigate={elem(shortcut.target, 1)}
            size="small"
            variant="outline"
            class={phone_size_styles()}
          >
            <Lucideicons.render! name={shortcut.icon} aria-hidden="true" />{shortcut.label}
          </.link>
        </li>
      </ul>
    </section>
    """
  end
end
