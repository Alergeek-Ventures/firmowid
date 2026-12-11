defmodule FirmowidWeb.Infrastructure.Components.UploadBadge do
  @moduledoc """
  The badge an upload control shows while its files are sent or read.
  """

  use FirmowidWeb, :html

  @doc """
  The pulsing badge in the corner of an upload control while files are sent
  or read: an arrow while sending or for one file, the count for more.
  Render it right after the control, in a positioned wrapper the size of the
  control (`relative flex`); `app.css` cuts the control's corner around it.
  Renders nothing when all is done.
  """
  attr :id, :string, required: true
  attr :uploading, :integer, required: true
  attr :processing, :integer, required: true

  @spec upload_badge(map()) :: Phoenix.LiveView.Rendered.t()
  def upload_badge(assigns) do
    ~H"""
    <span
      :if={@uploading > 0 or @processing > 0}
      id={@id}
      phx-hook="Tippy"
      data-tippy-content={
        gettext("The files are being processed and will be available in Firmowid in a few moments")
      }
      data-upload-badge
      class="flex items-center justify-center rounded-full bg-rust-600 px-1 text-[0.6875rem]/none font-semibold text-white tabular-nums motion-safe:animate-pulse"
    >
      <Lucideicons.arrow_up
        :if={@uploading > 0 or @processing == 1}
        class="size-3.5"
        aria-hidden="true"
      />
      <span :if={@uploading == 0 and @processing > 1}>{@processing}</span>
    </span>
    """
  end
end
