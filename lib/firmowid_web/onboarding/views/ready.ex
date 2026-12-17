defmodule FirmowidWeb.Onboarding.Views.Ready do
  @moduledoc """
  The last screen of the sign-up flow (Figma "09 – Gotowe"): the company is founded. The visitor
  may say where they heard of Firmowid, and goes on into the app, in the new company.

  The draft is gone by now, so the card shows the company that was founded.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidWeb.Onboarding.Components.StepPage
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Ksef
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Onboarding.Utilities.CardData
  alias FirmowidWeb.Onboarding.Utilities.DevPreview

  @impl true
  def mount(params, session, socket) do
    case DevPreview.ready(params) do
      nil -> mount_company(params, session, socket)
      preview -> {:ok, mount_preview(socket, preview)}
    end
  end

  # Development only: the screen for an example company, with the connections the `stan` parameter names.
  defp mount_preview(socket, preview) do
    assign(socket,
      focused: true,
      no_padding: true,
      page_title: pgettext("registration", "The company is ready"),
      current_user: nil,
      organization: preview.organization,
      card: preview.card,
      connections: preview.connections,
      heard_from: nil,
      trigger?: false
    )
  end

  defp mount_company(%{"firma" => organization_id}, _session, socket) do
    user = socket.assigns[:current_user]

    with %{} <- user,
         %{} = organization <- own_organization(user, organization_id) do
      connections = connections(user, organization)

      {:ok,
       assign(socket,
         # A page of its own, without the app's padding.
         focused: true,
         no_padding: true,
         page_title: pgettext("registration", "The company is ready"),
         organization: organization,
         card: card(organization, user, connections),
         connections: connections,
         heard_from: nil,
         trigger?: false
       )}
    else
      _no_company -> {:ok, push_navigate(socket, to: ~p"/rejestracja")}
    end
  end

  defp mount_company(_params, _session, socket), do: {:ok, push_navigate(socket, to: ~p"/rejestracja")}

  # Only a company the account belongs to is shown, and only the account's own.
  defp own_organization(user, organization_id) do
    user
    |> Core.list_active_members()
    |> Enum.find_value(fn member ->
      member.organization_id == organization_id && member.organization
    end)
  end

  # What the steps connected by now: KSeF and the bank each are :done, still :connecting (a bank waiting for its
  # consent, a KSeF the draft handed to the company is still making) or :none. A KSeF that is still connecting
  # has no credential yet, and no invoices have been fetched, so none are counted.
  defp connections(user, organization) do
    scope = Scope.new!(Core.load_member(user, organization.id), organization.id)

    ksef =
      cond do
        ksef_credential?(scope) -> :done
        ksef_connecting?(organization.id) -> :connecting
        true -> :none
      end

    bank =
      cond do
        Finances.list_bank_accounts!(scope: scope) != [] -> :done
        Finances.list_requisitions!(%{status: :pending}, scope: scope) != [] -> :connecting
        true -> :none
      end

    %{ksef: ksef, bank: bank}
  end

  # A company founded with KSeF connected holds its credential at once, while the session worker has yet to sign
  # in with it: the connection is there as long as the credential is not expired.
  defp ksef_credential?(scope), do: Ksef.connection_status!(scope: scope).status in [:connected, :connecting]

  # The draft stays after the founding only while KSeF still answers; it is marked with the company.
  defp ksef_connecting?(organization_id) do
    link = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_link}, tenant: nil}
    not is_nil(Core.get_connecting_onboarding_draft!(organization_id, scope: link))
  end

  defp all_connected?(%{ksef: :done, bank: :done}), do: true
  defp all_connected?(_connections), do: false

  # The stamps on the card are those of the steps that are done.
  defp stamped(connections) do
    [:industry] ++
      for({stamp, :done} <- [ksef: connections.ksef, bank: connections.bank], do: stamp)
  end

  # What is left to say about the steps that are not done, as the old first steps said it.
  defp connect_later_hint(%{ksef: ksef, bank: bank}) do
    ksef? = ksef != :none
    bank? = bank != :none

    cond do
      not ksef? and not bank? ->
        gettext("You can connect KSeF and the bank at any time in the settings.")

      not ksef? ->
        gettext("You can connect KSeF at any time in the settings.")

      not bank? ->
        gettext("You can connect the bank at any time in the settings.")

      true ->
        nil
    end
  end

  defp card(organization, user, connections) do
    scope = Scope.new!(Core.load_member(user, organization.id), organization.id)
    activity = activity(organization.nip, scope)
    {name, legal_form} = CardData.split_name(organization.name)

    %{
      name: name,
      legal_form: legal_form,
      bills_hourly: organization.bills_hourly,
      ksef_state: if(connections.ksef == :connecting, do: :connecting),
      bank_state: if(connections.bank == :connecting, do: :connecting),
      rows:
        CardData.rows(
          NIP: CardData.format_nip(organization.nip),
          Address: organization.address,
          PKD: activity,
          VAT: CardData.vat_label(organization.is_vat_payer)
        )
    }
  end

  # The registers' answer the lookup kept for this NIP.
  defp activity(nip, scope) do
    case Core.list_registered_companies!([nip], scope: scope) do
      [company | _others] -> Firmowid.Core.RegisteredCompany.activity(company)
      [] -> nil
    end
  end

  @impl true
  def handle_event("skad", %{"choice" => choice}, socket) do
    source = Enum.find(sources(), fn {_label, source} -> Atom.to_string(source) == choice end)
    chosen = if source, do: elem(source, 1)

    {:noreply, assign(socket, :heard_from, if(socket.assigns.heard_from == chosen, do: nil, else: chosen))}
  end

  # The form then posts to the switch of companies, which makes this one the active one and leads into the
  # app. The onboarding is over already: the company's founding finished it.
  def handle_event("wejdz", _params, socket) do
    %{current_user: user, organization: organization, heard_from: heard_from} = socket.assigns

    if heard_from,
      do:
        Analytics.capture_business_event(:heard_from_answered, user, organization.id, %{
          heard_from: heard_from
        })

    {:noreply, assign(socket, :trigger?, true)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.step_page
      step_id="step-ready"
      bars={:done}
      current_user={@current_user}
      card={@card}
      stamped={stamped(@connections)}
      active={if @connections.ksef == :connecting, do: :ksef}
      industry={@organization.industry}
      register
    >
      <div class="flex flex-col gap-4">
        <h1 class="text-[32px]/9 font-semibold tracking-[-0.6px] text-grey-900 lg:text-[42px]/12 lg:tracking-[-1.05px]">
          <%= if all_connected?(@connections) do %>
            {pgettext("registration", "The company is ready.")}
          <% else %>
            {gettext("The company is almost ready.")}
          <% end %>
        </h1>
        <p class="text-base/[22px] text-grey-700">
          <%= if all_connected?(@connections) do %>
            {pgettext("registration", "The card has all the stamps.")}
          <% else %>
            <span :if={@connections.bank == :done}>
              {gettext("Transfers will be matched with invoices.")}
            </span>
            <span :if={@connections.ksef == :connecting}>
              {pgettext(
                "registration",
                "KSeF is connecting in the background - the stamp will appear by itself once the invoices arrive."
              )}
            </span>
            {connect_later_hint(@connections)}
          <% end %>
        </p>
      </div>

      <.form
        for={%{}}
        id="ready-form"
        action={~p"/organizacja/przelacz"}
        method="post"
        phx-submit="wejdz"
        phx-trigger-action={@trigger?}
        class="flex flex-col gap-6"
      >
        <input type="hidden" name="organizacja" value={@organization.id} />
        <div class="flex flex-col gap-3">
          <div class="flex flex-col gap-0.5 text-sm/5">
            <p id="heard-label" class="font-medium text-grey-900">
              {pgettext("registration", "Where did you hear about Firmowid?")}
            </p>
            <p class="text-grey-600">
              {pgettext("registration", "Optional... but it helps us a lot.")}
            </p>
          </div>
          <div role="group" aria-labelledby="heard-label" class="flex flex-wrap gap-2">
            <.button
              :for={{label, source} <- sources()}
              id={"heard-" <> Atom.to_string(source)}
              variant="unstyled"
              type="button"
              aria-pressed={to_string(@heard_from == source)}
              phx-click="skad"
              phx-value-choice={source}
              class={[
                "cursor-pointer rounded-sm border px-3 py-1.5 text-sm font-medium transition-colors duration-100 ease-out max-md:min-h-12",
                if(@heard_from == source,
                  do: "border-teal-400 bg-teal-200 text-teal-700",
                  else: "border-grey-200 bg-white text-grey-700 hover:bg-grey-200"
                )
              ]}
            >
              {label}
            </.button>
          </div>
        </div>
        <.enter_button class="max-lg:hidden" />
      </.form>

      <:action>
        <.enter_button form="ready-form" />
      </:action>
    </.step_page>
    """
  end

  attr :form, :string, default: nil
  attr :class, :any, default: nil

  defp enter_button(assigns) do
    ~H"""
    <.button
      variant="special"
      type="submit"
      form={@form}
      class={["h-12 w-full gap-1.5 text-base/none lg:h-9", @class]}
    >
      {pgettext("registration", "Enter Firmowid")}
      <.figma_icon name="chevron_right" class="size-5" />
    </.button>
    """
  end

  defp sources do
    [
      {pgettext("registration", "Search engine"), :search},
      {pgettext("registration", "ChatGPT or another AI"), :ai_assistant},
      {pgettext("registration", "A friend"), :recommendation},
      {pgettext("registration", "My accountant"), :accountant},
      {pgettext("registration", "Social media"), :social_media},
      {pgettext("registration", "Somewhere else"), :other}
    ]
  end
end
