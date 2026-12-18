defmodule FirmowidWeb.Onboarding.Views.BankElsewhere do
  @moduledoc """
  What a browser without the flow's cookie sees when the bank sends it back (a bank's app opens the
  return link in its own browser). The bank is saved with the draft; the visitor goes back to the
  browser they started in, where the step goes on by itself. Not designed: a proposal.
  """
  use FirmowidWeb, :live_view

  import FirmowidWeb.Onboarding.Components.StepPage

  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CardData

  @impl true
  def mount(params, _session, socket) do
    # Only the states the bank return sends here say anything: anything else (a missing or
    # unknown "stan") did not come from the bank, so it must not claim success or failure.
    # The bank step is where the draft's own state is known, and its guard leads on from there.
    case params["stan"] do
      state when state in ["ok", "blad"] ->
        {:ok,
         assign(socket,
           focused: true,
           no_padding: true,
           page_title: pgettext("registration", "Connect the company account."),
           ok?: state == "ok"
         )}

      _unknown ->
        {:ok, push_navigate(socket, to: Navigation.path(:bank))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-bank-elsewhere"
      account={:none}
      bars={nil}
      card={CardData.from_draft(nil)}
      drawer={false}
      stamps?={false}
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]">
          <%= if @ok? do %>
            {pgettext("registration", "The bank is connected.")}
          <% else %>
            {pgettext("registration", "The connection with the bank did not work.")}
          <% end %>
        </h1>
        <p class="text-base/[22px] text-grey-700">
          {pgettext(
            "registration",
            "Go back to the browser where you started setting up the company - the step goes on there by itself."
          )}
        </p>
      </div>
    </.step_page>
    """
  end
end
