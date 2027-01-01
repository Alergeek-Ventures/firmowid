defmodule FirmowidWeb.Management.Components.CounterpartyParties do
  @moduledoc """
  The section of a counterparty's page about third parties on invoices (FA(3) `Podmiot3`).

  It lists the counterparties that take part in this buyer's invoices in a role
  (`Firmowid.Invoicing.CounterpartyThirdParty`), which the invoice wizard then suggests, and
  lets them be added, changed and removed. The page then gets `:third_parties_changed`. It also
  tells whose party the counterparty itself is, such as a school being a unit of its municipality.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias FirmowidWeb.Invoicing.Utilities.ThirdPartyRoles
  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias FirmowidWeb.Management.Utilities.Navigation

  @impl true
  def mount(socket), do: {:ok, attach_access_hook(socket, :scope)}

  @impl true
  def update(%{counterparty: counterparty, scope: scope} = assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if socket.assigns[:loaded_for] == counterparty.id,
        do: socket,
        else:
          socket
          |> assign(
            loaded_for: counterparty.id,
            editing: nil,
            can_manage?: Ash.can?({CounterpartyThirdParty, :create}, scope)
          )
          |> load_relations()

    {:ok, socket}
  end

  defp load_relations(%{assigns: %{counterparty: counterparty, scope: scope}} = socket) do
    assign(socket,
      relations:
        Invoicing.list_counterparty_third_parties!(%{buyer_id: counterparty.id},
          load: [party: [:display_label]],
          scope: scope
        ),
      party_of:
        Invoicing.list_counterparty_third_parties!(%{party_id: counterparty.id},
          load: [buyer: [:display_label]],
          scope: scope
        )
    )
  end

  @impl true
  def handle_event("add", _params, socket) do
    %{counterparty: counterparty, relations: relations, scope: scope} = socket.assigns
    taken = MapSet.new(relations, & &1.party_id)

    # A counterparty may have several roles, so those already listed stay among the options.
    options =
      %{status: :active}
      |> Invoicing.list_counterparties!(load: [:display_label], scope: scope)
      |> Enum.reject(&(&1.id == counterparty.id))
      |> Enum.sort_by(&{MapSet.member?(taken, &1.id), String.downcase(&1.display_label)})
      |> Enum.map(&{&1.display_label, &1.id})

    {:noreply,
     assign(socket, :editing, %{
       id: "new",
       form: %{"is_default" => "false"},
       errors: [],
       options: options
     })}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    relation = Enum.find(socket.assigns.relations, &(&1.id == id))

    form = %{
      "field" => relation |> ThirdPartyRoles.of() |> Atom.to_string(),
      "role_description" => relation.role_description,
      "share" => relation.share && Decimal.to_string(Decimal.normalize(relation.share), :normal),
      "is_default" => to_string(relation.is_default)
    }

    {:noreply, assign(socket, :editing, %{id: id, form: form, errors: [], options: []})}
  end

  def handle_event("change", %{"relation" => form}, socket),
    do: {:noreply, update(socket, :editing, &%{&1 | form: form, errors: []})}

  def handle_event("cancel", _params, socket), do: {:noreply, assign(socket, :editing, nil)}

  def handle_event("save", %{"relation" => form}, socket) do
    %{editing: editing, counterparty: counterparty, relations: relations, scope: scope} =
      socket.assigns

    result =
      case {ThirdPartyRoles.get(form["field"]), editing.id, form["party_id"]} do
        {nil, _id, _party_id} ->
          {:error, [gettext("Choose the role.")]}

        {_choice, "new", party_id} when party_id in [nil, ""] ->
          {:error, [gettext("Choose the counterparty.")]}

        {choice, "new", party_id} ->
          choice
          |> attributes(form)
          |> Map.merge(%{buyer_id: counterparty.id, party_id: party_id})
          |> Invoicing.create_counterparty_third_party(scope: scope)

        {choice, id, _party_id} ->
          relations
          |> Enum.find(&(&1.id == id))
          |> Invoicing.update_counterparty_third_party(attributes(choice, form), scope: scope)
      end

    case result do
      {:ok, _relation} ->
        send(self(), :third_parties_changed)
        {:noreply, socket |> assign(:editing, nil) |> load_relations()}

      {:error, %Ash.Error.Invalid{errors: errors}} ->
        messages = Enum.map(errors, &translate_error({&1.message, Map.get(&1, :vars, [])}))
        {:noreply, update(socket, :editing, &%{&1 | form: form, errors: Enum.uniq(messages)})}

      {:error, messages} when is_list(messages) ->
        {:noreply, update(socket, :editing, &%{&1 | form: form, errors: messages})}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    socket.assigns.relations
    |> Enum.find(&(&1.id == id))
    |> Invoicing.destroy_counterparty_third_party!(scope: socket.assigns.scope)

    send(self(), :third_parties_changed)
    {:noreply, socket |> assign(:editing, nil) |> load_relations()}
  end

  # What the form says about a relation; the share and the description go with their roles only.
  defp attributes(choice, form) do
    choice
    |> ThirdPartyRoles.attributes(form["role_description"])
    |> Map.merge(%{
      share: if(choice.id == :co_buyer and form["share"] not in [nil, ""], do: form["share"]),
      is_default: form["is_default"] == "true"
    })
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="rounded-lg bg-white p-6 shadow-card">
      <h3 class="role-tile-title">
        {gettext("Third parties on invoices")}
      </h3>
      <p class="mt-1 max-w-prose text-sm role-secondary">
        {gettext(
          "Recipients, payers and units that take part in this buyer's invoices. The invoice wizard suggests them; nothing is added on its own."
        )}
      </p>
      <div
        :if={@can_manage? and @editing == nil}
        class="mt-4 flex flex-row flex-wrap gap-2"
      >
        <.link
          :if={@counterparty.type == :company and is_nil(@counterparty.archived_at)}
          kind="button"
          variant="outline"
          size="small"
          navigate={Navigation.counterparty_new_path(%{"nalezy_do" => @counterparty.id})}
        >
          <Lucideicons.plus /> {gettext("New unit")}
        </.link>
        <.button
          type="button"
          variant="tertiary"
          size="small"
          phx-click="add"
          phx-target={@myself}
        >
          <Lucideicons.plus /> {gettext("Add a party")}
        </.button>
      </div>

      <ul :if={@party_of != []} id={"#{@id}-party-of"} class="mt-4 space-y-1">
        <li :for={relation <- @party_of} class="role-body text-grey-700">
          {gettext("%{role} on the invoices of:", role: ThirdPartyRoles.party_label(relation))}
          <.link
            kind="text"
            size="small"
            navigate={Navigation.counterparty_path(relation.buyer_id)}
          >
            {relation.buyer.display_label}
          </.link>
        </li>
      </ul>

      <ul :if={@relations != []} id={"#{@id}-list"} class="mt-4 divide-y divide-grey-200">
        <li :for={relation <- @relations} id={"#{@id}-#{relation.id}"} class="py-3">
          <div class="flex flex-row flex-wrap items-center justify-between gap-x-6 gap-y-2">
            <div class="min-w-0">
              <div class="flex flex-row flex-wrap items-center gap-x-2 gap-y-1">
                <.link
                  kind="unstyled"
                  navigate={Navigation.counterparty_path(relation.party_id)}
                  class="truncate role-card-title hover:underline"
                >
                  {relation.party.display_label}
                </.link>
                <.badge :if={relation.is_default} class="text-grey-700!">
                  {gettext("suggested first")}
                </.badge>
              </div>
              <p class="role-body text-grey-700">
                {ThirdPartyRoles.party_label(relation)}
                <span :if={relation.share}>
                  ({Decimal.to_string(Decimal.normalize(relation.share), :normal)}%)
                </span>
                <%!-- A unit may have no number at all. --%>
                <span :if={CounterpartyHelpers.identifier(relation.party) != "—"}>
                  · {CounterpartyHelpers.identifier(relation.party)}
                </span>
              </p>
            </div>
            <%!-- Icons with a hint, as on the rows of the time register: the label names the action. --%>
            <div :if={@can_manage? and @editing == nil} class="flex flex-row gap-1">
              <.tooltip
                id={"#{@id}-edit-hint-#{relation.id}"}
                text={gettext("Change")}
                variant="hint"
                placement="top"
              >
                <.icon_button
                  label={gettext("Change")}
                  native_title={false}
                  phx-click="edit"
                  phx-value-id={relation.id}
                  phx-target={@myself}
                >
                  <Lucideicons.pencil />
                </.icon_button>
              </.tooltip>
              <.tooltip
                id={"#{@id}-remove-hint-#{relation.id}"}
                text={gettext("Remove")}
                variant="hint"
                placement="top"
              >
                <.icon_button
                  label={gettext("Remove")}
                  native_title={false}
                  phx-click="remove"
                  phx-value-id={relation.id}
                  phx-target={@myself}
                  data-confirm={
                    gettext(
                      "Remove %{name} from this buyer's third parties? Issued invoices keep it.",
                      name: relation.party.display_label
                    )
                  }
                >
                  <Lucideicons.trash_2 />
                </.icon_button>
              </.tooltip>
            </div>
          </div>
          <.relation_form
            :if={@editing && @editing.id == relation.id}
            id={"#{@id}-form-#{relation.id}"}
            editing={@editing}
            myself={@myself}
          />
        </li>
      </ul>

      <p :if={@relations == [] and @editing == nil} class="mt-4 text-sm role-secondary">
        {gettext("No third parties yet.")}
      </p>

      <.relation_form
        :if={@editing && @editing.id == "new"}
        id={"#{@id}-form-new"}
        editing={@editing}
        myself={@myself}
      />
    </section>
    """
  end

  attr :id, :string, required: true
  attr :editing, :map, required: true
  attr :myself, :any, required: true

  # The role of a party, and for a new one the counterparty too.
  defp relation_form(assigns) do
    ~H"""
    <form
      id={@id}
      phx-change="change"
      phx-submit="save"
      phx-target={@myself}
      class="mt-4 flex flex-col gap-4 rounded-lg bg-grey-200/60 p-4"
    >
      <div class="grid gap-x-4 gap-y-3 sm:grid-cols-2">
        <.input
          :if={@editing.id == "new"}
          type="select"
          id={"#{@id}-party"}
          name="relation[party_id]"
          value={@editing.form["party_id"]}
          options={@editing.options}
          prompt={gettext("Choose the counterparty")}
          label={gettext("Counterparty")}
        />
        <.input
          type="select"
          id={"#{@id}-field"}
          name="relation[field]"
          value={@editing.form["field"]}
          options={ThirdPartyRoles.options()}
          prompt={gettext("Choose the role")}
          label={gettext("Role on the invoice")}
        />
        <.input
          :if={@editing.form["field"] == "other"}
          id={"#{@id}-role-description"}
          name="relation[role_description]"
          value={@editing.form["role_description"]}
          label={gettext("The role in your own words")}
          autocomplete="off"
        />
        <.input
          :if={@editing.form["field"] == "co_buyer"}
          id={"#{@id}-share"}
          name="relation[share]"
          value={@editing.form["share"]}
          label={gettext("Share in % (optional)")}
          autocomplete="off"
        />
      </div>
      <.input
        type="checkbox"
        id={"#{@id}-default"}
        name="relation[is_default]"
        value={@editing.form["is_default"]}
        label={gettext("Suggest right under the buyer on every new invoice")}
      />
      <p :for={message <- @editing.errors} class="text-red-700 role-body" role="alert">
        {message}
      </p>
      <div class="flex flex-row justify-end gap-2">
        <.button type="button" size="small" variant="outline" phx-click="cancel" phx-target={@myself}>
          {gettext("Cancel")}
        </.button>
        <.button type="submit" size="small" variant="tertiary">{gettext("Save")}</.button>
      </div>
    </form>
    """
  end
end
