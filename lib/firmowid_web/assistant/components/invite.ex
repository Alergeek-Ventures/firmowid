defmodule FirmowidWeb.Assistant.Components.Invite do
  @moduledoc """
  An invitation created in the conversation: its code and link to copy, or why they no longer work.
  The invitation comes from `Presentation.invites/2`. The browser copies the values itself, so
  the code never comes back in an event.
  """
  use FirmowidWeb, :html

  alias Firmowid.Core.UserRole
  alias Firmowid.TimeFormatter
  alias FirmowidUI.Components.Button
  alias Phoenix.LiveView.Rendered

  attr :id, :string, required: true, doc: "The tool call that created the invitation."
  attr :invite, :map, required: true, doc: "The invitation, or nil when it was deleted."

  @doc "Renders the invitation's role, validity, code and link."
  @spec card(map()) :: Rendered.t()
  def card(assigns) do
    assigns = assign(assigns, :state, state(assigns.invite))

    ~H"""
    <section
      id={"assistant-invite-#{@id}"}
      class="flex flex-col gap-3 rounded-lg border border-grey-200 px-4 pbs-3.5 pbe-4"
      aria-label={gettext("Invitation")}
    >
      <p :if={@state != :active} class="text-sm/snug text-grey-600">{inactive(@state)}</p>
      <%= if @state == :active do %>
        <div class="flex flex-col gap-0.5">
          <h4 class="text-sm/snug font-semibold text-grey-900">
            {gettext("Invitation: %{role}", role: UserRole.label(@invite.role))}
          </h4>
          <p class="text-xs/snug text-grey-600">
            {gettext("Valid until %{date}. It works once.",
              date: TimeFormatter.format_date(@invite.expires_at)
            )}
          </p>
        </div>
        <dl class="flex flex-col divide-y divide-grey-200 border-y border-grey-200">
          <.copyable
            id={"assistant-invite-code-#{@id}"}
            label={gettext("Code")}
            value={@invite.invite_code}
          />
          <.copyable
            id={"assistant-invite-link-#{@id}"}
            label={pgettext("invitation", "Link")}
            value={url(~p"/rejestracja/zespol?#{[kod: @invite.invite_code]}")}
          />
        </dl>
        <p class="text-xs/snug text-grey-600">
          {gettext(
            "Send the code or the link to the invited person only. Anyone who has it can join."
          )}
        </p>
      <% end %>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true

  defp copyable(assigns) do
    ~H"""
    <div class="grid grid-cols-[3rem_minmax(0,1fr)_auto] items-center gap-x-3 py-1.5 text-sm">
      <dt class="text-grey-600">{@label}</dt>
      <dd class="truncate font-medium text-grey-900 select-all">{@value}</dd>
      <Button.button
        id={@id}
        type="button"
        variant="outline"
        size="small"
        class="pointer-coarse:min-block-11"
        phx-hook="CopyToClipboard"
        data-copy-text={@value}
      >
        <span data-copy-label class="flex items-center gap-1.5">
          <Lucideicons.copy class="size-4" aria-hidden="true" />{gettext("Copy")}
        </span>
        <span data-copy-done class="hidden">{gettext("Copied")}</span>
      </Button.button>
    </div>
    """
  end

  defp state(nil), do: :deleted
  defp state(%{consumed_at: %DateTime{}}), do: :used

  defp state(%{expires_at: expires_at}),
    do: if(DateTime.after?(expires_at, DateTime.utc_now()), do: :active, else: :expired)

  defp inactive(:deleted), do: gettext("This invitation was deleted.")
  defp inactive(:used), do: gettext("Someone has already joined with this invitation.")
  defp inactive(:expired), do: gettext("This invitation has expired. Ask for a new one.")
end
