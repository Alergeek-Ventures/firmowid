defmodule FirmowidWeb.Organization.Components.BankEntry do
  @moduledoc """
  The words of a bank in the bank pickers, and the hint that leads from one entry of a bank to the
  other. GoCardless lists some banks twice, and whoever picks the wrong entry cannot log in (see
  `FirmowidWeb.Organization.Utilities.BankPicker`).
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  alias Firmowid.Finances.Institution
  alias FirmowidWeb.Organization.Utilities.BankPicker
  alias Phoenix.LiveView.Rendered

  @doc "Renders the bank's name and, for a bank listed twice, the service its customers log in to."
  @spec bank_label(map()) :: Rendered.t()
  attr :institution, Institution, required: true

  def bank_label(assigns) do
    assigns = assign(assigns, :service, BankPicker.login_service(assigns.institution.id))

    ~H"""
    <span class="flex min-w-0 flex-col">
      <%!-- Three lines, so "Corporate" at the end of a name still shows on a phone. --%>
      <span class="line-clamp-3" title={@institution.name}>{@institution.name}</span>
      <span :if={@service} class="text-xs wrap-break-word text-grey-600">
        {gettext("Login: %{service}", service: @service)}
      </span>
    </span>
    """
  end

  @doc """
  Renders the hint that the bank has another entry, with a button that connects it. `event` is the
  one the picker's own banks send.
  """
  @spec other_entry_hint(map()) :: Rendered.t()
  attr :institution, Institution, required: true, doc: "the other entry"
  attr :event, :string, required: true

  def other_entry_hint(assigns) do
    assigns = assign(assigns, :service, BankPicker.login_service(assigns.institution.id))

    ~H"""
    <span class="block">
      {gettext("This bank is on the list twice. If you could not log in, try the other one.")}
    </span>
    <.button
      id="bank-other-entry"
      variant="unstyled"
      type="button"
      phx-click={@event}
      phx-value-id={@institution.id}
      phx-value-days={@institution.transaction_total_days}
      phx-disable-with
      class="mt-1 block cursor-pointer rounded py-1 text-left font-medium underline underline-offset-2 hover:no-underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-black"
    >
      {gettext("Connect %{bank}", bank: @institution.name)}
    </.button>
    <span :if={@service} class="block text-xs">
      {gettext("Login: %{service}", service: @service)}
    </span>
    """
  end
end
