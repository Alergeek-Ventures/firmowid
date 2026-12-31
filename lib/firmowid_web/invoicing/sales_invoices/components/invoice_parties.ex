defmodule FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceParties do
  @moduledoc """
  Step 1 of the sales invoice wizard: who the invoice is for.

  Two states of one step. Without a buyer it is the buyer's picker: the recent invoices to
  issue alike, the search and the counterparties. With a buyer it is the list of the parties
  on the invoice, the buyer first, then its third parties (FA(3) `Podmiot3`):

    * "Change" opens an accordion in a row, one at a time: the party's data for this invoice,
      optionally saved to its counterparty too, or the picker that puts another counterparty
      in its place;
    * what is known about the buyer is suggested and never added on its own: the buyer it is
      a unit of, the parties it has by default, and its other remembered parties
      (`Firmowid.Invoicing.CounterpartyThirdParty`);
    * a role under the list opens a slot with the picker, and a party of no counterparty is
      typed by hand;
    * the summary tells who gets the invoice in KSeF and what still blocks the next step.

  The buyer is chosen by the wizard itself (`select_counterparty`, `select_base_invoice`
  and its form for a buyer typed by hand). This component keeps the third parties on the
  draft and reports each change: `{:creator_draft_updated, draft}`, `{:select_counterparty,
  id}` for a buyer picked in an accordion, and `:creator_draft_gone` when another tab
  finished the draft.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.SearchableSelect
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import FirmowidWeb.Invoicing.Components.CounterpartyList
  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Changes.StaleRecord
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.EuVatNumber
  alias Firmowid.Invoicing.IdentifierNormalization
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Invoicing.Validations.ValidateThirdParties
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.Ksef.Obligation
  alias FirmowidWeb.Invoicing.Utilities.ThirdPartyRoles
  alias FirmowidWeb.Management.Utilities.CounterpartyHelpers
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation

  # The roles with a button of their own; the rare ones share "Another role".
  @main [:branch, :other_recipient, :payer, :local_government_unit, :employee]
  @rare [:vat_group_member, :co_buyer, :other]

  # The roles that make a counterparty a unit of its buyer, so the invoice goes to the buyer.
  @unit_roles [:recipient, :local_government_unit, :vat_group_member]

  @recent_invoices 3
  @suggested 3

  # How many of the buyer's latest invoices are read for the parties they named.
  @history_invoices 10

  @heading "text-lg/tight font-medium text-grey-900"

  # The fields of the buyer's question whether its address is in another country.
  @address_country_fields ["different_address_country", "address_country"]

  # The buyer's fields of a draft and the fields of a counterparty's card they are saved to.
  @buyer_card_fields [
    buyer_full_name: :full_name,
    buyer_given_name: :given_name,
    buyer_surname: :surname,
    buyer_id: :tax_id,
    buyer_address: :address
  ]

  @doc "The wizard's buyer fields for a counterparty, as `WizardState.update_counterparty` takes them."
  @spec buyer_attributes(Counterparty.t()) :: map()
  def buyer_attributes(counterparty) do
    %{
      counterparty_id: counterparty.id,
      buyer_type: counterparty.type,
      buyer_id: counterparty.tax_id,
      buyer_full_name: counterparty.full_name,
      buyer_given_name: counterparty.given_name,
      buyer_surname: counterparty.surname,
      buyer_display_name: counterparty.display_name,
      buyer_address: counterparty.address,
      buyer_pesel: counterparty.pesel,
      buyer_country: counterparty.country,
      # A newly picked buyer's address is in the country of its tax ID, unless it names another.
      buyer_address_country: CountryCodes.other_address_country(counterparty.address, counterparty.country),
      buyer_email: counterparty.email,
      buyer_phone: counterparty.phone,
      buyer_description: counterparty.description
    }
  end

  @doc "Whether the draft has a buyer, a counterparty or one typed by hand."
  @spec buyer?(map()) :: boolean()
  def buyer?(draft) do
    Enum.any?(
      [draft.counterparty_id, draft.buyer_full_name, draft.buyer_given_name, draft.buyer_surname],
      &(&1 not in [nil, ""])
    )
  end

  @doc "The name a third party is listed under."
  @spec party_name(map()) :: String.t()
  def party_name(%{type: :individual} = party),
    do: [party.given_name, party.surname] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" ")

  def party_name(party), do: party.full_name || ""

  @doc "The role of a third party as the wizard names it; its own words for the other role."
  @spec role_label(map()) :: String.t()
  defdelegate role_label(party), to: ThirdPartyRoles, as: :party_label

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> attach_access_hook(:scope)
     |> assign(
       query: "",
       results: [],
       # The slot a role opened, its picker shown: nil or `%{field, description}`.
       open: nil,
       # The open accordion: `%{id, form, errors, swap?, confirm}`, where `id` is "buyer", the
       # position of a party or "new" (a party typed by hand), `swap?` shows the picker instead
       # and `confirm` is the counterparty a save waits to be confirmed for, `%{name}`.
       editing: nil,
       # The suggestions the user closed: "unit:<counterparty id>" or the id of a relation.
       dismissed: MapSet.new(),
       # Whose changes were also saved to the counterparty: "buyer" or a party's position.
       recorded: MapSet.new(),
       relations_of: :none,
       relations: [],
       # The parties the buyer's latest invoices named and the address book does not remember:
       # `%{id, name, identifier, party}`, the newest invoice first.
       history: [],
       unit_of: nil
     )}
  end

  @impl true
  def update(assigns, socket) do
    {:ok, socket |> assign(assigns) |> load_relations() |> load_results()}
  end

  # What the address book remembers about the buyer: its parties, and the one buyer it is a
  # unit of. Read again only when the buyer's counterparty changes.
  defp load_relations(%{assigns: %{draft: %{counterparty_id: id}, relations_of: id}} = socket), do: socket

  defp load_relations(%{assigns: %{draft: %{counterparty_id: nil}}} = socket) do
    assign(socket, relations_of: nil, relations: [], history: [], unit_of: nil)
  end

  defp load_relations(%{assigns: %{draft: %{counterparty_id: id}, scope: scope}} = socket) do
    relations =
      %{buyer_id: id}
      |> Invoicing.list_counterparty_third_parties!(load: [party: [:display_label]], scope: scope)
      |> Enum.reject(&(&1.party.archived_at != nil))

    unit_of =
      %{party_id: id}
      |> Invoicing.list_counterparty_third_parties!(
        load: [buyer: [:display_label], party: [:display_label]],
        scope: scope
      )
      |> Enum.filter(&(&1.role in @unit_roles and is_nil(&1.buyer.archived_at)))
      |> case do
        [relation] -> relation
        _none_or_several -> nil
      end

    assign(socket,
      relations_of: id,
      relations: relations,
      history: history(id, relations, scope),
      unit_of: unit_of
    )
  end

  # The parties of the buyer's latest issued documents, a correction too, each once and in the
  # role of the newest document that named it. A party the address book remembers for the buyer
  # is left to it.
  defp history(buyer_id, relations, scope) do
    remembered = MapSet.new(relations, & &1.party_id)

    %{submission: :confirmed, listing_sort: :newest, limit: @history_invoices, documents: true}
    |> Invoicing.list_sales_invoices!(
      query: [filter: [counterparty_id: buyer_id]],
      load: [third_parties: [counterparty: [:display_label]]],
      scope: scope
    )
    |> Enum.flat_map(& &1.third_parties)
    |> Enum.filter(
      &(&1.role in ThirdPartyRole.issuable() and
          not MapSet.member?(remembered, &1.counterparty_id) and
          not archived?(&1.counterparty))
    )
    |> Enum.uniq_by(&same_party_key/1)
    |> Enum.map(&history_party/1)
  end

  defp archived?(%Counterparty{archived_at: archived_at}), do: archived_at != nil
  defp archived?(_no_counterparty), do: false

  # What makes two parties the same one: the counterparty, or for a party typed by hand its
  # identifier and name.
  defp same_party_key(%{counterparty_id: id}) when is_binary(id), do: id
  defp same_party_key(party), do: {party.internal_id || party.tax_id, party_name(party)}

  # A counterparty's party is suggested with the counterparty's data of today, a party typed by
  # hand as the invoice stated it; both in the role the invoice gave them.
  defp history_party(%{counterparty: %Counterparty{} = counterparty} = party) do
    %{
      id: party.id,
      name: counterparty.display_label,
      identifier: known_identifier(counterparty),
      party: ThirdPartyInput.from_counterparty(counterparty, role_attributes(party))
    }
  end

  defp history_party(party) do
    attributes =
      party
      |> Map.take(ThirdPartyInput.fields())
      |> Map.put(:send_email, ThirdPartyInput.send_email_by_default?(party.role, party.email))

    %{
      id: party.id,
      name: party_name(party),
      identifier: known_identifier(party),
      party: struct(ThirdPartyInput, attributes)
    }
  end

  # The counterparties of the picker on the screen, without those the invoice already names.
  defp load_results(socket) do
    case picker_for(socket.assigns) do
      nil ->
        assign(socket, :results, [])

      _picker ->
        %{draft: draft, scope: scope, query: query} = socket.assigns
        taken = [draft.counterparty_id | Enum.map(draft.third_parties, & &1.counterparty_id)]
        search = if String.trim(query) == "", do: nil, else: String.trim(query)

        results =
          %{search: search, status: :active, limit: 25}
          |> Invoicing.list_counterparties!(load: [:display_label], scope: scope)
          |> Enum.reject(&(&1.id in taken))

        assign(socket, :results, results)
    end
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("search", %{"q" => query}, socket) do
    {:noreply, socket |> assign(:query, query) |> load_results()}
  end

  # Enter in the search takes the first counterparty.
  def handle_event("enter", _params, socket) do
    case socket.assigns.results do
      [first | _rest] -> {:noreply, pick(socket, first.id)}
      [] -> {:noreply, socket}
    end
  end

  def handle_event("pick", %{"id" => id}, socket), do: {:noreply, pick(socket, id)}

  # A role under the list: a new slot of that role, its picker open. "Another role" starts
  # with the first rare one and lets the slot choose among them.
  def handle_event("add_slot", %{"id" => "rare"}, socket),
    do: {:noreply, open(socket, %{field: hd(@rare), description: ""})}

  def handle_event("add_slot", %{"id" => id}, socket),
    do: {:noreply, open(socket, %{field: ThirdPartyRoles.get(id).id, description: ""})}

  def handle_event("slot_role", %{"id" => id} = params, socket) do
    {:noreply,
     assign(socket, :open, %{
       field: ThirdPartyRoles.get(id).id,
       description: params["description"] || ""
     })}
  end

  # A party of no counterparty: a slot with the fields, the role chosen among them.
  def handle_event("add_manual", _params, socket) do
    form = %{
      "field" => "",
      "name" => "",
      "identifier" => "",
      "address" => "",
      "country" => "PL",
      "role_description" => "",
      "share" => ""
    }

    {:noreply,
     assign(socket,
       editing: %{id: "new", form: form, errors: %{}, swap?: false, confirm: nil},
       open: nil,
       query: ""
     )}
  end

  # "Cancel" of a picker: an accordion goes back to its fields, a new slot goes away.
  def handle_event("cancel", _params, %{assigns: %{editing: %{swap?: true}}} = socket) do
    {:noreply, socket |> update(:editing, &%{&1 | swap?: false}) |> assign(:query, "") |> load_results()}
  end

  def handle_event("cancel", _params, socket), do: {:noreply, close(socket)}

  # "Change": the accordion of the row, or closed again when it is the open one.
  def handle_event("edit", %{"id" => id}, socket) do
    id = slot_id(id)

    if match?(%{id: ^id}, socket.assigns.editing),
      do: {:noreply, close(socket)},
      else: {:noreply, edit(socket, id)}
  end

  def handle_event("edit_change", %{"party" => form} = params, socket) do
    {:noreply, update(socket, :editing, &change(&1, form, params["_target"], socket.assigns.draft))}
  end

  # "Choose another counterparty": the accordion shows the picker in place of the fields.
  def handle_event("edit_swap", _params, socket) do
    {:noreply, socket |> update(:editing, &%{&1 | swap?: true}) |> assign(:query, "") |> load_results()}
  end

  def handle_event("edit_save", %{"party" => form}, socket) do
    editing = change(socket.assigns.editing, form, nil, socket.assigns.draft)
    {:noreply, socket |> assign(:editing, editing) |> save(editing.id, editing.form, false)}
  end

  # The save that changes the counterparty too, confirmed or called off in its modal.
  def handle_event("edit_confirm", _params, %{assigns: %{editing: %{confirm: %{}} = editing}} = socket) do
    {:noreply, save(socket, editing.id, editing.form, true)}
  end

  # Confirmed twice, such as by a double click: the first one saved and closed the accordion.
  def handle_event("edit_confirm", _params, socket), do: {:noreply, socket}

  def handle_event("edit_confirm_cancel", _params, %{assigns: %{editing: %{}}} = socket) do
    {:noreply, update(socket, :editing, &%{&1 | confirm: nil})}
  end

  # The modal closed twice, such as by Escape and its button at once.
  def handle_event("edit_confirm_cancel", _params, socket), do: {:noreply, socket}

  def handle_event("edit_cancel", _params, socket), do: {:noreply, close(socket)}

  # The buyer is a unit of another counterparty: that one becomes the buyer, the unit a party.
  def handle_event("accept_unit", _params, %{assigns: %{unit_of: %{} = relation}} = socket) do
    %{draft: draft, scope: scope} = socket.assigns

    case WizardState.update_counterparty(draft, buyer_attributes(relation.buyer), scope: scope) do
      {:ok, draft} ->
        unit = ThirdPartyInput.from_counterparty(relation.party, role_attributes(relation))

        parties =
          Enum.reject(draft.third_parties, &(&1.counterparty_id == relation.buyer_id)) ++ [unit]

        {:noreply,
         socket
         |> assign(:draft, draft)
         |> put_parties(parties)
         |> close()
         |> open_invalid(length(parties) - 1)}

      {:error, %{errors: [%StaleRecord{}]}} ->
        send(self(), :creator_draft_gone)
        {:noreply, socket}

      # The buyer's counterparty lacks what an invoice needs, such as its NIP.
      {:error, _invalid_buyer} ->
        LiveToast.send_toast(
          :error,
          gettext("The counterparty details need completing — correct the form.")
        )

        {:noreply, socket}
    end
  end

  # A suggested party of the buyer, accepted.
  def handle_event("add_relation", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.relations, &(&1.id == id)) do
      nil ->
        {:noreply, socket}

      relation ->
        # A second click of the same button finds the party already on the invoice.
        if on_invoice?(socket.assigns.draft, relation) do
          {:noreply, socket}
        else
          party = ThirdPartyInput.from_counterparty(relation.party, role_attributes(relation))
          parties = socket.assigns.draft.third_parties ++ [party]

          {:noreply, socket |> put_parties(parties) |> load_results() |> open_invalid(length(parties) - 1)}
        end
    end
  end

  # A party of the buyer's earlier invoices, accepted.
  def handle_event("add_history", %{"id" => id}, socket) do
    %{history: history, draft: draft} = socket.assigns

    case Enum.find(history, &(&1.id == id)) do
      # A second click of the same button finds the party already on the invoice.
      %{party: party} ->
        if on_invoice?(draft, party) do
          {:noreply, socket}
        else
          parties = draft.third_parties ++ [party]

          {:noreply, socket |> put_parties(parties) |> load_results() |> open_invalid(length(parties) - 1)}
        end

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("dismiss", %{"key" => key}, socket), do: {:noreply, update(socket, :dismissed, &MapSet.put(&1, key))}

  def handle_event("remove_party", %{"id" => id}, socket) do
    index = String.to_integer(id)
    parties = List.delete_at(socket.assigns.draft.third_parties, index)

    # The positions after the removed one shift, so what is tied to a position starts over.
    {:noreply,
     socket
     |> assign(editing: nil, recorded: MapSet.new())
     |> put_parties(parties)
     |> load_results()}
  end

  # × of the buyer: back to the picker. The other parties stay and wait for the next buyer.
  def handle_event("remove_buyer", _params, socket) do
    %{draft: draft, scope: scope} = socket.assigns

    case WizardState.clear_counterparty(draft, scope: scope) do
      {:ok, draft} ->
        send(self(), {:creator_draft_updated, draft})

        {:noreply,
         socket
         |> assign(draft: draft, open: nil, editing: nil, query: "", recorded: MapSet.new())
         |> load_relations()
         |> load_results()}

      {:error, %{errors: [%StaleRecord{}]}} ->
        send(self(), :creator_draft_gone)
        {:noreply, socket}
    end
  end

  def handle_event("next", _params, socket) do
    if ValidateThirdParties.errors(socket.assigns.draft.third_parties) == [],
      do: {:noreply, push_patch(socket, to: socket.assigns.next_path)},
      else: {:noreply, socket}
  end

  defp slot_id("buyer"), do: "buyer"
  defp slot_id(id), do: String.to_integer(id)

  defp open(socket, open), do: socket |> assign(open: open, editing: nil, query: "") |> load_results()

  defp close(socket), do: socket |> assign(open: nil, editing: nil, query: "") |> load_results()

  # A counterparty picked: as the buyer, which the wizard itself sets, or for a role.
  defp pick(%{assigns: %{editing: %{id: "buyer", swap?: true}}} = socket, id) do
    send(self(), {:select_counterparty, id})
    socket |> update(:recorded, &MapSet.delete(&1, "buyer")) |> close()
  end

  # No buyer yet: the wizard sets the one picked, as a click on its row does.
  defp pick(%{assigns: %{editing: nil, open: nil}} = socket, id) do
    send(self(), {:select_counterparty, id})
    socket
  end

  defp pick(%{assigns: %{draft: draft, scope: scope, editing: editing, open: open}} = socket, id) do
    counterparty = Counterparty.get!(id, scope: scope)

    # A row being changed keeps its role and its place; a new slot goes last.
    {attributes, index} =
      case editing do
        %{swap?: true, id: index} ->
          {draft.third_parties |> Enum.at(index) |> Map.take([:role, :role_description, :share]), index}

        nil ->
          attributes =
            open.field |> ThirdPartyRoles.get() |> ThirdPartyRoles.attributes(open.description)

          {Map.put(attributes, :share, nil), length(draft.third_parties)}
      end

    party = ThirdPartyInput.from_counterparty(counterparty, attributes)

    parties =
      if index < length(draft.third_parties),
        do: List.replace_at(draft.third_parties, index, party),
        else: draft.third_parties ++ [party]

    socket
    |> update(:recorded, &MapSet.delete(&1, index))
    |> put_parties(parties)
    |> close()
    |> open_invalid(index)
  end

  # Replaces the draft's third parties and tells the wizard, which shows the draft elsewhere.
  defp put_parties(%{assigns: %{draft: draft, scope: scope}} = socket, parties) do
    attributes = Enum.map(parties, &Map.take(&1, ThirdPartyInput.fields()))

    case WizardState.update_third_parties(draft, %{third_parties: attributes}, scope: scope) do
      {:ok, draft} ->
        send(self(), {:creator_draft_updated, draft})
        assign(socket, :draft, draft)

      {:error, %{errors: [%StaleRecord{}]}} ->
        send(self(), :creator_draft_gone)
        socket
    end
  end

  # ---------------------------------------------------------------------------
  # The accordion of a row
  # ---------------------------------------------------------------------------

  defp edit(%{assigns: %{draft: draft}} = socket, "buyer") do
    form = %{
      "name" => draft.buyer_full_name || "",
      "given_name" => draft.buyer_given_name || "",
      "surname" => draft.buyer_surname || "",
      "identifier" => draft.buyer_id || "",
      "address" => draft.buyer_address || "",
      "different_address_country" => if(draft.buyer_address_country, do: "true", else: "false"),
      "address_country" => draft.buyer_address_country || "",
      "only_here" => "false"
    }

    assign(socket,
      editing: %{
        id: "buyer",
        form: form,
        errors: %{},
        swap?: false,
        confirm: nil,
        # Whether the user answered the address country question here, which the address
        # typed then no longer answers for them.
        country_chosen?: false,
        # The answer the draft holds, which stands again when the address no longer names a
        # country, such as after a town's first letters matched a city abroad.
        saved_answer: Map.take(form, @address_country_fields)
      },
      open: nil,
      query: ""
    )
  end

  defp edit(%{assigns: %{draft: draft}} = socket, index) do
    party = Enum.at(draft.third_parties, index)
    field_id = ThirdPartyRoles.of(party)

    form =
      party
      |> Map.take([:given_name, :surname, :address])
      |> Map.new(fn {field, value} -> {Atom.to_string(field), value || ""} end)
      |> Map.merge(%{
        "field" => Atom.to_string(field_id),
        "name" => party.full_name || "",
        "identifier" => party.internal_id || party.tax_id || "",
        "country" => party.country || "PL",
        "role_description" => if(field_id == :other, do: party.role_description || "", else: ""),
        "share" => if(party.share, do: Decimal.to_string(party.share, :normal), else: ""),
        "only_here" => "false"
      })

    errors = form_errors(draft.third_parties, index)

    assign(socket,
      editing: %{id: index, form: form, errors: errors, swap?: false, confirm: nil},
      open: nil,
      query: ""
    )
  end

  # A change in the buyer's accordion. The address answers its question about the address
  # country until the user does. An answer sent along with another field, or with the save, is
  # left out: it may have been read from the page before the address changed it.
  defp change(%{id: "buyer"} = editing, form, ["party", field], _draft) when field in @address_country_fields do
    %{editing | form: Map.merge(editing.form, form), country_chosen?: true}
  end

  defp change(%{id: "buyer"} = editing, form, target, draft) do
    form = Map.merge(editing.form, Map.drop(form, @address_country_fields))

    if target == ["party", "address"] and not editing.country_chosen?,
      do: %{editing | form: answer_from_address(form, draft.buyer_country, editing.saved_answer)},
      else: %{editing | form: form}
  end

  defp change(editing, form, _target, _draft), do: %{editing | form: Map.merge(editing.form, form)}

  # The answer the buyer's address gave the question, until the user gives their own.
  defp recognized?(%{id: "buyer", country_chosen?: false, form: form}, tax_id_country) do
    form["different_address_country"] == "true" and
      form["address_country"] == CountryCodes.address_country(form["address"], tax_id_country)
  end

  defp recognized?(_editing, _tax_id_country), do: false

  # A Polish buyer's address naming no country may still be abroad: a hint says so.
  defp address_hint?(%{id: "buyer", form: form}, "PL") do
    form["different_address_country"] != "true" and String.trim(form["address"]) != "" and
      is_nil(CountryCodes.address_country(form["address"], "PL"))
  end

  defp address_hint?(_editing, _tax_id_country), do: false

  # An address naming no country leaves the draft's answer.
  defp answer_from_address(form, tax_id_country, saved_answer) do
    case CountryCodes.address_country(form["address"], tax_id_country) do
      nil ->
        Map.merge(form, saved_answer)

      country ->
        if country == CountryCodes.normalize(tax_id_country),
          do: Map.merge(form, %{saved_answer | "different_address_country" => "false"}),
          else: Map.merge(form, %{"different_address_country" => "true", "address_country" => country})
    end
  end

  # A party that was just added without what its role needs: its accordion opens on the error.
  defp open_invalid(%{assigns: %{draft: draft}} = socket, index) do
    if index < length(draft.third_parties) and form_errors(draft.third_parties, index) != %{},
      do: edit(socket, index),
      else: socket
  end

  # What is wrong with one party, by the field of the accordion that states it.
  defp form_errors(parties, index) do
    for %{index: ^index, field: field} = error <- ValidateThirdParties.errors(parties),
        reduce: %{} do
      errors ->
        message = Gettext.gettext(Firmowid.Gettext, error.message, Map.new(error.vars))
        Map.put_new(errors, form_field(field), message)
    end
  end

  defp form_field(field) when field in [:full_name, :given_name, :surname], do: :name
  defp form_field(field) when field in [:tax_id, :internal_id], do: :identifier
  defp form_field(field) when field in [:role, :role_description, :share, :address], do: field
  defp form_field(_field), do: :base

  # The buyer's data on this invoice, checked as the wizard checks any buyer.
  defp save(%{assigns: %{draft: draft, scope: scope}} = socket, "buyer", form, confirmed?) do
    names =
      if draft.buyer_type == :individual,
        do: %{
          buyer_given_name: blank_to_nil(form["given_name"]),
          buyer_surname: blank_to_nil(form["surname"])
        },
        else: %{
          buyer_full_name: blank_to_nil(form["name"]),
          buyer_id: blank_to_nil(form["identifier"])
        }

    attributes =
      names
      |> Map.put(:buyer_address, blank_to_nil(form["address"]))
      # Off, the address is in the country of the buyer's tax ID.
      |> Map.put(
        :buyer_address_country,
        if(form["different_address_country"] == "true", do: blank_to_nil(form["address_country"]))
      )

    # The address country stays on the invoice: a counterparty has one country, so an address in
    # another one stays on the invoice too.
    card_attributes =
      for {field, value} <- attributes,
          Keyword.has_key?(@buyer_card_fields, field),
          not (field == :buyer_address and is_binary(attributes.buyer_address_country)),
          into: %{},
          do: {Keyword.fetch!(@buyer_card_fields, field), value}

    # The short name of the counterparty no longer stands for a name typed over it.
    attributes =
      if Enum.any?(
           Map.keys(names) -- [:buyer_id],
           &(Map.fetch!(draft, &1) != Map.fetch!(names, &1))
         ),
         do: Map.put(attributes, :buyer_display_name, nil),
         else: attributes

    changeset = WizardState.changeset_to_update_buyer_details(draft, attributes, scope: scope)

    if changeset.valid? do
      save_or_ask(
        socket,
        card_changes(socket, form, draft.counterparty_id, card_attributes),
        confirmed?,
        fn socket, card ->
          save_buyer(socket, changeset, card)
        end
      )
    else
      errors =
        for error <- changeset.errors, reduce: %{} do
          found ->
            Map.put_new(
              found,
              buyer_form_field(Map.get(error, :field)),
              translate_error({error.message, Map.get(error, :vars, [])})
            )
        end

      update(socket, :editing, &%{&1 | errors: errors})
    end
  end

  # Someone typed by hand: a company by default, in Poland, as the buyer typed by hand is.
  defp save(%{assigns: %{draft: draft}} = socket, "new", form, confirmed?) do
    party = struct(ThirdPartyInput, type: :company, send_email: false)
    save_party(socket, form, party, length(draft.third_parties), confirmed?)
  end

  defp save(%{assigns: %{draft: draft}} = socket, index, form, confirmed?) do
    save_party(socket, form, Enum.at(draft.third_parties, index), index, confirmed?)
  end

  # The buyer's data checked by the changeset, saved to the draft and, with `card`, to its
  # counterparty.
  defp save_buyer(socket, changeset, card) do
    case Ash.update(changeset) do
      {:ok, updated} ->
        send(self(), {:creator_draft_updated, updated})
        socket |> assign(:draft, updated) |> record("buyer", card) |> close()

      {:error, %{errors: [%StaleRecord{}]}} ->
        send(self(), :creator_draft_gone)
        socket
    end
  end

  # A save that changes nothing on a counterparty's card goes through at once; one that does
  # waits to be confirmed in the modal.
  defp save_or_ask(socket, %{counterparty: counterparty}, false, _save) do
    update(socket, :editing, &%{&1 | confirm: %{name: counterparty.display_label}})
  end

  defp save_or_ask(socket, card, _confirmed?, save), do: save.(socket, card)

  # What a save would change on the counterparty's card, with the counterparty. Nothing when
  # the changes stay on this invoice, the party has no counterparty, the user may not change
  # counterparties, or the card already says the same.
  defp card_changes(socket, form, counterparty_id, attributes) do
    %{scope: scope, can_manage_counterparties: can_manage?} = socket.assigns

    if is_binary(counterparty_id) and can_manage? and form["only_here"] != "true" do
      case Counterparty.get(counterparty_id, load: [:display_label], scope: scope) do
        {:ok, counterparty} ->
          fields =
            if counterparty.type == :individual,
              do: [:given_name, :surname, :address],
              else: [:full_name, :tax_id, :internal_id, :address]

          changes =
            for {field, value} <- Map.take(attributes, fields),
                not same?(field, Map.fetch!(counterparty, field), value, counterparty.country),
                into: %{},
                do: {field, value}

          if changes != %{}, do: %{counterparty: counterparty, changes: changes}

        # The counterparty was removed since: the change stays on the invoice.
        {:error, _error} ->
          nil
      end
    end
  end

  # A tax ID written another way, such as a NIP with dashes, is the same tax ID.
  defp same?(:tax_id, old, new, country) do
    IdentifierNormalization.normalize_tax_id(old, country) ==
      IdentifierNormalization.normalize_tax_id(new, country)
  end

  defp same?(_field, old, new, _country), do: old == new

  defp save_party(%{assigns: %{draft: draft}} = socket, form, party, index, confirmed?) do
    case ThirdPartyRoles.get(form["field"]) do
      nil ->
        update(
          socket,
          :editing,
          &%{&1 | form: form, errors: %{role: gettext("Choose the role.")}}
        )

      field ->
        changed = party_attributes(party, field, form)
        party = Map.merge(party, changed)

        parties =
          if index < length(draft.third_parties),
            do: List.replace_at(draft.third_parties, index, party),
            else: draft.third_parties ++ [party]

        case form_errors(parties, index) do
          errors when errors == %{} ->
            # The counterparty keeps the identifier the field did not hold.
            save_or_ask(
              socket,
              card_changes(socket, form, party.counterparty_id, changed),
              confirmed?,
              fn socket, card ->
                socket |> put_parties(parties) |> record(index, card) |> close()
              end
            )

          errors ->
            update(socket, :editing, &%{&1 | form: form, errors: errors})
        end
    end
  end

  # What the fields of the accordion say about a party.
  defp party_attributes(party, field, form) do
    names =
      if party.type == :individual,
        do: %{
          given_name: blank_to_nil(form["given_name"]),
          surname: blank_to_nil(form["surname"])
        },
        else: %{full_name: blank_to_nil(form["name"])}

    # A counterparty's party keeps its country; one typed by hand states it in the form.
    country =
      if party.counterparty_id,
        do: party.country,
        else: CountryCodes.normalize(form["country"] || "PL")

    names
    |> Map.merge(ThirdPartyRoles.attributes(field, form["role_description"]))
    |> Map.merge(%{
      share: if(field.id == :co_buyer, do: blank_to_nil(form["share"])),
      address: blank_to_nil(form["address"]),
      country: country
    })
    |> Map.merge(identifiers(%{party | country: country}, form["identifier"]))
  end

  # The field shows the internal ID, or else the tax ID, and changes only the one it holds; the
  # other stays as it was. An internal ID cleared or typed over with a tax ID is gone.
  defp identifiers(party, identifier) do
    typed_tax_id = tax_id(identifier, party.country)

    cond do
      typed_internal_id = polish?(party.country) && internal_id(identifier) ->
        %{internal_id: typed_internal_id}

      party.internal_id && typed_tax_id ->
        %{internal_id: nil, tax_id: typed_tax_id}

      party.internal_id ->
        %{internal_id: nil}

      true ->
        %{tax_id: typed_tax_id}
    end
  end

  # One field takes both identifiers: an internal ID is a NIP, a dash and five digits.
  defp internal_id(identifier) do
    compact = String.replace(identifier || "", ~r/\s/, "")
    if Regex.match?(~r/^\d{10}-\d{5}$/, compact), do: compact
  end

  # The tax ID as FA(3) takes it for the country: a NIP as its digits, an EU VAT number without
  # separators and without the country's prefix, which KSeF states apart (KodUE).
  defp tax_id(identifier, country) do
    compact = String.replace(identifier || "", ~r/\s/, "")

    cond do
      compact == "" ->
        nil

      polish?(country) ->
        if(internal_id(identifier), do: nil, else: String.replace(compact, "-", ""))

      CountryCodes.eu_country?(country) ->
        compact
        |> EuVatNumber.normalize()
        |> EuVatNumber.strip_prefix(CountryCodes.normalize(country))

      true ->
        compact
    end
  end

  defp polish?(country), do: CountryCodes.normalize(country || "PL") == "PL"

  defp buyer_form_field(field) when field in [:buyer_full_name, :buyer_given_name, :buyer_surname], do: :name

  defp buyer_form_field(:buyer_id), do: :identifier
  defp buyer_form_field(:buyer_address), do: :address
  defp buyer_form_field(_field), do: :base

  # The changes of a confirmed save go to the counterparty's card, and its row says so.
  defp record(socket, id, nil), do: update(socket, :recorded, &MapSet.delete(&1, id))

  defp record(socket, id, %{counterparty: counterparty, changes: changes}) do
    case Counterparty.update(counterparty, changes, scope: socket.assigns.scope) do
      {:ok, _counterparty} ->
        update(socket, :recorded, &MapSet.put(&1, id))

      {:error, _error} ->
        LiveToast.send_toast(
          :error,
          gettext("The invoice was changed, but the counterparty could not be saved. Correct it on its card.")
        )

        update(socket, :recorded, &MapSet.delete(&1, id))
    end
  end

  defp blank_to_nil(value) do
    case String.trim(value || "") do
      "" -> nil
      text -> text
    end
  end

  # ---------------------------------------------------------------------------
  # Roles and suggestions
  # ---------------------------------------------------------------------------

  defp field_hint(:branch), do: gettext("A shop or a plant of the buyer")
  defp field_hint(:other_recipient), do: gettext("The goods go to another company")
  defp field_hint(:payer), do: gettext("Another company pays")

  defp field_hint(:local_government_unit), do: gettext("A school, a nursery, a social welfare centre")

  defp field_hint(:employee), do: gettext("Buys on behalf of the company")

  defp role_attributes(relation), do: Map.take(relation, [:role, :role_description, :share])

  # Whether the invoice already names the party in that role: a remembered relation's
  # counterparty, or a party of an earlier invoice.
  defp on_invoice?(draft, %{party_id: party_id, role: role}) do
    Enum.any?(draft.third_parties, &(&1.counterparty_id == party_id and &1.role == role))
  end

  defp on_invoice?(draft, party) do
    Enum.any?(
      draft.third_parties,
      &(same_party_key(&1) == same_party_key(party) and &1.role == party.role)
    )
  end

  # The buyer it would be better to issue the invoice to, unless the user declined.
  defp unit_suggestion(%{unit_of: nil}), do: nil

  defp unit_suggestion(%{unit_of: relation, dismissed: dismissed, draft: draft}) do
    key = "unit:#{draft.counterparty_id}"

    if not MapSet.member?(dismissed, key) do
      %{
        key: key,
        buyer: relation.buyer.display_label,
        buyer_identifier: known_identifier(relation.buyer),
        unit: relation.party.display_label,
        unit_identifier: known_identifier(relation.party),
        role: relation.role
      }
    end
  end

  # The identifier that tells a suggested counterparty apart from one of a similar name, the
  # same as in the list of counterparties; nil when there is none.
  defp known_identifier(party) do
    case CounterpartyHelpers.identifier(party) do
      "—" -> nil
      identifier -> identifier
    end
  end

  defp identified_name(name, nil), do: name
  defp identified_name(name, identifier), do: "#{name} (#{identifier})"

  # The parties the buyer's invoices get by default, offered right under the buyer.
  defp default_suggestions(%{relations: relations, dismissed: dismissed, draft: draft}) do
    for relation <- relations,
        relation.is_default and not on_invoice?(draft, relation) and
          not MapSet.member?(dismissed, relation.id) do
      %{
        id: relation.id,
        name: relation.party.display_label,
        identifier: known_identifier(relation.party),
        role: relation.role,
        label: role_label(relation)
      }
    end
  end

  # The buyer's other remembered parties, then the parties of its earlier invoices. A role the
  # invoice already names is not suggested again.
  defp suggested(%{relations: relations, history: history, draft: draft}) do
    taken = MapSet.new(draft.third_parties, &ThirdPartyRoles.of/1)

    remembered =
      for relation <- relations,
          not relation.is_default and not on_invoice?(draft, relation),
          not MapSet.member?(taken, ThirdPartyRoles.of(relation)) do
        %{
          event: "add_relation",
          id: relation.id,
          name: relation.party.display_label,
          identifier: known_identifier(relation.party),
          label: role_label(relation),
          source: gettext("remembered for the buyer")
        }
      end

    earlier =
      for %{party: party} = entry <- history,
          not on_invoice?(draft, party),
          not MapSet.member?(taken, ThirdPartyRoles.of(party)) do
        %{
          event: "add_history",
          id: entry.id,
          name: entry.name,
          identifier: entry.identifier,
          label: role_label(party),
          source: gettext("from earlier invoices")
        }
      end

    Enum.take(remembered ++ earlier, @suggested)
  end

  # What the picker on the screen is for; nil when none is shown.
  defp picker_for(%{editing: %{swap?: true}}),
    do: %{title: gettext("Choose another counterparty"), buyer?: false, recent?: false}

  defp picker_for(%{open: %{field: id}}) do
    title = if id in @rare, do: gettext("Another role"), else: ThirdPartyRoles.label(id)
    %{title: title, buyer?: false, recent?: false}
  end

  defp picker_for(%{draft: draft}), do: if(not buyer?(draft), do: %{title: nil, buyer?: true, recent?: true})

  # ---------------------------------------------------------------------------
  # Rendering
  # ---------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    %{draft: draft} = assigns
    errors = ValidateThirdParties.errors(draft.third_parties)

    assigns =
      assign(assigns,
        buyer?: buyer?(draft),
        picker: picker_for(assigns),
        unit: unit_suggestion(assigns),
        defaults: default_suggestions(assigns),
        suggested: suggested(assigns),
        invalid: errors |> Enum.map(& &1.index) |> Enum.uniq(),
        blocked: errors |> Enum.uniq_by(& &1.index) |> length(),
        role_options: ThirdPartyRoles.options(),
        rare_options: ThirdPartyRoles.options(@rare),
        main: @main,
        heading: @heading
      )

    ~H"""
    <div id={@id}>
      <%!-- Without a buyer: who the invoice is for, and nothing else. --%>
      <section :if={not @buyer?} id="buyer-picker" class="flex max-w-3xl flex-col gap-4">
        <p :if={@draft.third_parties != []} id="kept-parties" class="text-sm/snug text-grey-700">
          {gettext("Staying on the invoice: %{parties}. Choose the buyer.",
            parties:
              Enum.map_join(@draft.third_parties, ", ", &"#{party_name(&1)} (#{role_label(&1)})")
          )}
        </p>
        <.picker
          picker={@picker}
          query={@query}
          results={@results}
          recent={Enum.take(@last_invoices, recent_count())}
          myself={@myself}
          bare?
        />
        <%!-- The buyer of no counterparty: the wizard's form for one typed by hand. --%>
        <div class="flex flex-row">
          <.button
            type="button"
            size="small"
            variant="outline"
            phx-click={show_modal("counterparty-modal")}
          >
            <Lucideicons.pencil /> {gettext("Enter the buyer manually")}
          </.button>
        </div>
      </section>

      <%!-- With a buyer: the parties on the left, what it comes to and "Next" on the right, or under
      the parties where the step has no room for both. The sidebar takes a share of the window, so
      the room of the step decides, not the window. The container holds only the grid: in browsers
      where it also contains layout, the fixed modal below would be placed inside it. --%>
      <div :if={@buyer?} class="@container">
        <div class="grid grid-cols-1 items-start gap-x-10 gap-y-8 @5xl:grid-cols-[minmax(0,48rem)_minmax(0,1fr)]">
          <%!-- Three sections, further from each other than anything inside them. --%>
          <div class="flex flex-col gap-12">
            <section
              aria-label={gettext("Parties on the invoice")}
              class="@container flex flex-col gap-3"
            >
              <p :if={@copied_invoice && @copied_invoice.number} class="text-sm/snug text-grey-600">
                {gettext("Copied from invoice %{number}.", number: @copied_invoice.number)}
              </p>
              <%!-- Columns only where the name has room beside them; the sidebar takes a share of the
            window, so the room of the section decides, not the window. Without it the role and the
            identifier go under the name, as in the list of counterparties on phones.
            TODO(design-review): provisional: the role and the identifier on lines of their own;
            alternative: both on one line. --%>
              <div
                id="parties"
                class="grid grid-cols-[minmax(0,1fr)_max-content] gap-x-3 gap-y-2 @xl:grid-cols-[minmax(0,1fr)_10rem_11rem_max-content] @xl:gap-x-6"
              >
                <div class="col-span-full grid grid-cols-subgrid items-center px-4 py-1 text-sm/snug text-grey-600">
                  <p>{gettext("Party")}</p>
                  <p class="hidden @xl:block">{gettext("Role")}</p>
                  <p class="hidden @xl:block">{pgettext("sales invoice creator", "Identifier")}</p>
                </div>

                <.party_row
                  id="buyer"
                  name={@invoice.buyer_display_name_label}
                  person?={@draft.buyer_type == :individual}
                  role={gettext("Buyer")}
                  identifier={@draft.buyer_id || @draft.buyer_pesel}
                  recorded?={MapSet.member?(@recorded, "buyer")}
                  remove="remove_buyer"
                  open?={match?(%{id: "buyer"}, @editing)}
                  myself={@myself}
                >
                  <.accordion
                    editing={@editing}
                    person?={@draft.buyer_type == :individual}
                    counterparty_id={@draft.counterparty_id}
                    tax_id_country={@draft.buyer_country}
                    can_record?={@can_manage_counterparties}
                    role_options={[]}
                    picker={@picker}
                    query={@query}
                    results={@results}
                    myself={@myself}
                  />
                </.party_row>

                <%!-- What is known about the buyer, right under it: offered, never done for the user. --%>
                <.suggestion
                  :if={@copied_invoice && @copied_invoice.address_choice}
                  id="suggestion-address"
                >
                  {gettext("The counterparty's address has changed since the copied invoice.")}
                  <:action
                    :for={
                      {source, address, title} <- [
                        {"counterparty", @copied_invoice.address_choice.counterparty,
                         gettext("Current, from the counterparty")},
                        {"invoice", @copied_invoice.address_choice.invoice,
                         gettext("From the copied invoice")}
                      ]
                    }
                    event="choose_copied_address"
                    value={source}
                    chosen?={@draft.buyer_address == address}
                    title={address}
                  >
                    {title}
                  </:action>
                </.suggestion>
                <.suggestion :if={@unit} id="suggestion-unit" target={@myself}>
                  <span class="font-medium text-grey-900">{unit_text(@unit)}</span>
                  {gettext("Issue the invoice to it and add this counterparty in that role.")}
                  <:action event="accept_unit" accent?>
                    {gettext("Issue to: %{buyer}", buyer: @unit.buyer)}
                  </:action>
                  <:action event="dismiss" value={@unit.key}>{gettext("No, keep the buyer")}</:action>
                </.suggestion>
                <.suggestion
                  :for={default <- @defaults}
                  id={"suggestion-#{default.id}"}
                  dismiss={default.id}
                  target={@myself}
                >
                  <span class="font-medium text-grey-900">{default_text(default)}</span>
                  <:action event="add_relation" value={default.id} accent? plus?>
                    {if default.role == :payer,
                      do: gettext("Add the payer"),
                      else: gettext("Add to the invoice")}
                  </:action>
                </.suggestion>

                <.party_row
                  :for={{party, index} <- Enum.with_index(@draft.third_parties)}
                  id={index}
                  name={party_name(party)}
                  person?={party.type == :individual or party.role == :employee}
                  role={role_label(party)}
                  identifier={party.internal_id || party.tax_id}
                  invalid?={index in @invalid}
                  recorded?={MapSet.member?(@recorded, index)}
                  remove="remove_party"
                  open?={match?(%{id: ^index}, @editing)}
                  myself={@myself}
                >
                  <.accordion
                    editing={@editing}
                    person?={party.type == :individual}
                    counterparty_id={party.counterparty_id}
                    can_record?={@can_manage_counterparties}
                    role_options={@role_options}
                    picker={@picker}
                    query={@query}
                    results={@results}
                    myself={@myself}
                  />
                </.party_row>
              </div>

              <%!-- The slot a role opened, until someone is picked for it. --%>
              <.picker
                :if={@open}
                picker={@picker}
                query={@query}
                results={@results}
                relations={usual(assigns)}
                open={@open}
                rare_options={@rare_options}
                myself={@myself}
              />

              <%!-- A party of no counterparty: the fields in place, the role among them. --%>
              <div
                :if={match?(%{id: "new"}, @editing)}
                id="party-new"
                class="flex flex-col gap-3 rounded-lg border border-grey-200 p-4"
              >
                <p class="text-sm font-medium text-grey-700">
                  {gettext("Enter the details manually")}
                </p>
                <.accordion
                  editing={@editing}
                  person?={false}
                  role_options={@role_options}
                  picker={@picker}
                  query={@query}
                  results={@results}
                  myself={@myself}
                />
              </div>
            </section>

            <%!-- Who else this buyer's invoices usually name: one click adds a row. --%>
            <section
              :if={@suggested != []}
              aria-labelledby="suggested-heading"
              class="flex flex-col gap-3"
            >
              <h2 id="suggested-heading" class={@heading}>{gettext("Suggested for this buyer")}</h2>
              <div id="suggested" class="flex flex-col gap-2">
                <div
                  :for={row <- @suggested}
                  class="flex flex-row items-center gap-3 rounded-md bg-teal-50 px-4 py-3 text-sm/snug text-grey-700 max-sm:flex-col max-sm:items-start"
                >
                  <p class="min-w-0 flex-1 wrap-anywhere">
                    <span class="font-medium text-grey-900">
                      {identified_name(row.name, row.identifier)}
                    </span>
                    {gettext("as: %{role}", role: row.label)}
                    <span class="text-grey-600">({row.source})</span>
                  </p>
                  <.button
                    type="button"
                    size="small"
                    variant="tertiary"
                    accent="teal"
                    phx-click={row.event}
                    phx-value-id={row.id}
                    phx-target={@myself}
                    class="sm:-my-1.5"
                  >
                    <Lucideicons.plus /> {gettext("Add to the invoice")}
                  </.button>
                </div>
              </div>
            </section>

            <%!-- What can be added: actions, lighter than anything that is on the invoice. --%>
            <section aria-labelledby="roles-heading" class="flex flex-col gap-3">
              <h2 id="roles-heading" class={@heading}>{gettext("Add to the invoice")}</h2>
              <div id="roles" class="flex flex-row flex-wrap items-center gap-2">
                <.button
                  :for={id <- @main}
                  type="button"
                  size="small"
                  variant="outline"
                  phx-click="add_slot"
                  phx-value-id={id}
                  phx-target={@myself}
                  title={field_hint(id)}
                >
                  <Lucideicons.plus /> {ThirdPartyRoles.label(id)}
                </.button>
                <.button
                  type="button"
                  size="small"
                  variant="outline"
                  phx-click="add_slot"
                  phx-value-id="rare"
                  phx-target={@myself}
                >
                  <Lucideicons.plus /> {gettext("Another role")}
                </.button>
                <%!-- Not a role but the way to a party of no counterparty: last, behind a rule. --%>
                <span class="mx-2 h-5 w-px bg-grey-300" aria-hidden="true"></span>
                <.button
                  type="button"
                  size="small"
                  variant="outline"
                  id="add-manual-party"
                  phx-click="add_manual"
                  phx-target={@myself}
                >
                  <Lucideicons.pencil /> {gettext("Enter the details manually")}
                </.button>
              </div>
            </section>
          </div>

          <aside id="parties-summary" class="flex flex-col">
            <%!-- Neither a pro forma nor, by default, a private person's invoice goes to KSeF, so nobody
          sees it there. --%>
            <section
              :if={@invoice.ksef_invoice_kind != :pro_forma and not outside_ksef?(@invoice, @draft)}
              aria-labelledby="summary-heading"
              class="flex flex-col gap-3"
            >
              <h2 id="summary-heading" class={@heading}>{pgettext("invoice parties", "Summary")}</h2>
              <.recipients
                buyer={@invoice.buyer_display_name_label}
                parties={@draft.third_parties}
                class="rounded-lg bg-grey-200/60 p-4 wrap-anywhere"
              />
            </section>
            <%!-- The end of the step as the next steps have it: "Next" last, on the right. --%>
            <div class="mt-12 flex w-full flex-col gap-3">
              <p
                :if={@blocked > 0}
                id="parties-problems"
                role="alert"
                class="flex items-start gap-2 rounded-md bg-brick-100 px-3 py-2 text-sm/snug text-brick-900"
              >
                <Lucideicons.triangle_alert class="mt-0.5 size-4 shrink-0" />
                {ngettext(
                  "Correct %{count} party to go on",
                  "Correct %{count} parties to go on",
                  @blocked
                )}
              </p>
              <.button
                type="button"
                phx-click="next"
                phx-target={@myself}
                phx-disable-with={gettext("Processing...")}
                variant="primary"
                accent="teal"
                class="h-11 w-full max-w-44 self-end"
                disabled={@blocked > 0}
              >
                {pgettext("sales invoice creator", "Next")}
              </.button>
            </div>
          </aside>
        </div>
      </div>

      <%!-- A save that changes the counterparty's card too waits here to be confirmed. --%>
      <.modal
        :if={@editing && @editing.confirm}
        id="party-confirm"
        show
        on_cancel={JS.push("edit_confirm_cancel", target: @myself)}
      >
        <:header>
          <h3 class="text-lg font-semibold text-grey-900">
            {gettext("Save the changes to the counterparty “%{name}” too?",
              name: @editing.confirm.name
            )}
          </h3>
        </:header>

        <p class="text-sm text-grey-700">
          {gettext("They will change on the next invoices.")}
        </p>

        <div class="mt-6 flex w-full flex-col-reverse gap-3 sm:flex-row sm:justify-end">
          <.button
            type="button"
            variant="tertiary"
            phx-click={JS.exec("data-cancel", to: "#party-confirm")}
          >
            {gettext("Cancel")}
          </.button>
          <.button
            id="party-confirm-save"
            type="button"
            variant="primary"
            accent="teal"
            phx-click="edit_confirm"
            phx-target={@myself}
          >
            {gettext("Save")}
          </.button>
        </div>
      </.modal>
    </div>
    """
  end

  defp recent_count, do: @recent_invoices

  # The buyer's remembered parties that fit the role of the open slot.
  defp usual(%{open: %{field: field}, relations: relations, draft: draft, query: query}) do
    if String.trim(query) == "",
      do:
        relations
        |> Enum.filter(&(ThirdPartyRoles.of(&1) == field and not on_invoice?(draft, &1)))
        |> Enum.take(@suggested),
      else: []
  end

  # The names stay as they are written: the sentence is built around them.
  defp unit_text(suggestion) do
    unit = identified_name(suggestion.unit, suggestion.unit_identifier)
    buyer = identified_name(suggestion.buyer, suggestion.buyer_identifier)

    case suggestion.role do
      :local_government_unit ->
        gettext("%{unit} is a local government unit of: %{buyer}.", unit: unit, buyer: buyer)

      :vat_group_member ->
        gettext("%{unit} is a VAT group member of: %{buyer}.", unit: unit, buyer: buyer)

      _branch ->
        gettext("%{unit} is a branch of: %{buyer}.", unit: unit, buyer: buyer)
    end
  end

  defp default_text(%{role: :payer, name: name, identifier: identifier}),
    do: gettext("Usually paid by: %{name}.", name: identified_name(name, identifier))

  # The role stands in brackets of its own, so the identifier joins it there.
  defp default_text(%{name: name, identifier: identifier, label: label}) do
    gettext("Usually on this buyer's invoices: %{name} (%{role}).",
      name: name,
      role: [identifier, label] |> Enum.reject(&is_nil/1) |> Enum.join(", ")
    )
  end

  defp outside_ksef?(invoice, draft) do
    invoice
    |> Map.put(:third_parties, draft.third_parties)
    |> Obligation.of_invoice()
    |> Obligation.outside_ksef_allowed?()
  end

  @doc """
  Who gets the invoice in KSeF and who is only named on it: the buyer, and the third parties
  by whether they have a Polish NIP or an internal ID.
  """
  attr :buyer, :string, required: true
  attr :parties, :list, required: true
  attr :class, :any, default: nil

  @spec recipients(map()) :: Phoenix.LiveView.Rendered.t()
  def recipients(assigns) do
    {visible, named} = Enum.split_with(assigns.parties, &ThirdPartyInput.ksef_access?/1)
    assigns = assign(assigns, visible: visible, named: named)

    ~H"""
    <div id="invoice-recipients" class={["flex flex-col gap-4 text-sm/snug text-grey-700", @class]}>
      <div class="flex flex-col gap-1.5">
        <p class="flex items-center gap-2 font-medium text-grey-900">
          <Lucideicons.eye class="size-4 shrink-0 text-grey-600" />
          {gettext("Will see the invoice in KSeF")}
        </p>
        <ul class="flex flex-col gap-1 pl-6">
          <li>{@buyer} <span class="text-grey-600">({gettext("Buyer")})</span></li>
          <li :for={party <- @visible}>
            {party_name(party)} <span class="text-grey-600">({role_label(party)})</span>
          </li>
        </ul>
      </div>
      <div :if={@named != []} class="flex flex-col gap-1.5">
        <p class="flex items-center gap-2 font-medium text-grey-900">
          <Lucideicons.printer class="size-4 shrink-0 text-grey-600" />
          {gettext("Only on the printout")}
        </p>
        <ul class="flex flex-col gap-1 pl-6">
          <li :for={party <- @named}>
            {party_name(party)} <span class="text-grey-600">({role_label(party)})</span>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  # A suggestion about the buyer above it, in a tinted box: what is known and what a click does.
  attr :id, :string, required: true
  attr :dismiss, :string, default: nil, doc: "the key × closes it under, where no action does"
  attr :target, :any, default: nil, doc: "the component its actions go to; the wizard without it"
  slot :inner_block, required: true

  slot :action, required: true do
    attr :event, :string, required: true
    attr :value, :string
    attr :accent?, :boolean
    attr :plus?, :boolean
    attr :chosen?, :boolean
    attr :title, :string
  end

  defp suggestion(assigns) do
    ~H"""
    <div
      id={@id}
      role="status"
      class="col-span-full flex flex-row items-start gap-3 rounded-md bg-teal-50 px-4 py-3 text-sm/snug text-grey-700"
    >
      <Lucideicons.lightbulb class="size-5 shrink-0 text-teal-700" />
      <div class="flex min-w-0 flex-1 flex-col gap-2.5">
        <p class="wrap-anywhere">{render_slot(@inner_block)}</p>
        <div class="flex flex-row flex-wrap gap-2">
          <.button
            :for={action <- @action}
            type="button"
            size="small"
            variant={if action[:accent?] || action[:chosen?], do: "tertiary", else: "outline"}
            accent={if action[:accent?] || action[:chosen?], do: "teal"}
            phx-click={action.event}
            phx-value-id={action[:value]}
            phx-value-key={action[:value]}
            phx-target={@target}
            title={action[:title]}
            aria-pressed={if is_boolean(action[:chosen?]), do: to_string(action[:chosen?])}
            class="max-w-full"
          >
            <Lucideicons.plus :if={action[:plus?]} />
            <%!-- A name cut here stands whole in the sentence above. --%>
            <span class="truncate">{render_slot(action)}</span>
          </.button>
        </div>
      </div>
      <.icon_button
        :if={@dismiss}
        label={gettext("Close the suggestion")}
        phx-click="dismiss"
        phx-value-key={@dismiss}
        phx-target={@target}
        class="-m-1.5"
      >
        <Lucideicons.x />
      </.icon_button>
    </div>
    """
  end

  # A party on the invoice: a white row with an accent edge, and under it, joined to it, the
  # accordion "Change" opens. The name carries the weight; the rest of the row stays quiet.
  attr :id, :any, required: true, doc: "\"buyer\" or the position of a third party"
  attr :name, :string, required: true
  attr :person?, :boolean, required: true
  attr :role, :string, required: true
  attr :identifier, :string, default: nil
  attr :invalid?, :boolean, default: false
  attr :recorded?, :boolean, default: false
  attr :remove, :string, required: true
  attr :open?, :boolean, required: true
  attr :myself, :any, required: true
  slot :inner_block, required: true

  defp party_row(assigns) do
    ~H"""
    <div id={"party-#{@id}"} class="col-span-full grid grid-cols-subgrid">
      <div class={[
        "col-span-full grid min-h-12 grid-cols-subgrid items-center rounded-md border-l-2 border-teal-600 bg-white px-4 py-3 text-sm",
        @open? && "rounded-b-none"
      ]}>
        <div class="flex min-w-0 flex-col gap-0.5">
          <div class="flex min-w-0 flex-row items-start gap-2 @xl:items-center">
            <Lucideicons.user
              :if={@person?}
              class="mt-0.5 size-4 shrink-0 text-grey-500 @xl:mt-0"
            />
            <Lucideicons.building_2
              :if={not @person?}
              class="mt-0.5 size-4 shrink-0 text-grey-500 @xl:mt-0"
            />
            <span class="min-w-0 font-medium wrap-anywhere text-grey-900 @xl:truncate">{@name}</span>
          </div>
          <p :if={@recorded?} class="pl-6 text-xs text-grey-600">
            {gettext("also saved to the counterparty")}
          </p>
        </div>
        <p class="col-span-full pl-6 wrap-anywhere text-grey-600 @xl:col-span-1 @xl:truncate @xl:pl-0">
          {@role}
        </p>
        <p
          :if={not @invalid?}
          class="col-span-full pl-6 wrap-anywhere text-grey-600 tabular-nums @xl:col-span-1 @xl:truncate @xl:pl-0"
        >
          {@identifier}
        </p>
        <p
          :if={@invalid?}
          class="col-span-full flex items-center gap-1.5 pl-6 font-medium text-brick-700 @xl:col-span-1 @xl:pl-0"
        >
          <Lucideicons.triangle_alert class="size-4 shrink-0" /> {gettext("Needs correcting")}
        </p>
        <%!-- Icons with a hint, as on the rows of the time register: the label names the action. --%>
        <div class="col-start-2 row-start-1 -my-1.5 flex flex-row items-center justify-end gap-1 self-start @xl:col-start-auto @xl:row-start-auto @xl:self-auto">
          <.tooltip
            id={"party-#{@id}-edit-hint"}
            text={gettext("Change")}
            variant="hint"
            placement="top"
          >
            <.icon_button
              label={gettext("Change")}
              native_title={false}
              phx-click="edit"
              phx-value-id={@id}
              phx-target={@myself}
              aria-expanded={to_string(@open?)}
              aria-controls={"party-#{@id}-details"}
              class="aria-expanded:bg-grey-200"
            >
              <Lucideicons.pencil />
            </.icon_button>
          </.tooltip>
          <.tooltip
            id={"party-#{@id}-remove-hint"}
            text={gettext("Remove")}
            variant="hint"
            placement="top"
          >
            <.icon_button
              label={gettext("Remove from the invoice: %{name}", name: @name)}
              native_title={false}
              phx-click={@remove}
              phx-value-id={@id}
              phx-target={@myself}
            >
              <Lucideicons.x />
            </.icon_button>
          </.tooltip>
        </div>
      </div>
      <div
        :if={@open?}
        id={"party-#{@id}-details"}
        class="col-span-full rounded-b-md border border-t-0 border-grey-200 p-4"
      >
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  # What the accordion of a row holds: the fields of the party, or the picker that puts another
  # counterparty in its place. The ids carry the row's, so the fields of one row are never
  # taken for those of the row that was open before.
  attr :editing, :map, default: nil
  attr :person?, :boolean, required: true
  attr :counterparty_id, :string, default: nil

  attr :tax_id_country, :string,
    default: nil,
    doc: "the buyer's tax ID country, shown in its identifier field"

  attr :can_record?, :boolean, default: false
  attr :role_options, :list, required: true, doc: "the roles to choose from; none for the buyer"
  attr :picker, :map, default: nil
  attr :query, :string, required: true
  attr :results, :list, required: true
  attr :myself, :any, required: true

  defp accordion(%{editing: %{swap?: true}} = assigns) do
    ~H"""
    <.picker picker={@picker} query={@query} results={@results} myself={@myself} bare? cancel? />
    """
  end

  defp accordion(assigns) do
    %{editing: editing} = assigns

    assigns =
      assign(assigns,
        # A party typed by hand: the role comes first and no counterparty stands behind it.
        new?: editing.id == "new",
        buyer?: editing.id == "buyer",
        dom_id: "party-form-#{editing.id}",
        # The buyer's address may be in another country than the one of its tax ID.
        address_country:
          if(editing.id == "buyer",
            do:
              to_form(
                %{
                  "different_address_country" => editing.form["different_address_country"],
                  "address_country" => editing.form["address_country"]
                },
                as: "party",
                id: "party-form-#{editing.id}"
              )
          ),
        recognized?: recognized?(editing, assigns.tax_id_country),
        address_hint?: address_hint?(editing, assigns.tax_id_country),
        focus: if(editing.id == "new", do: "field", else: "identifier"),
        # Only a party of no counterparty states its country here.
        country:
          if(editing.id != "buyer" and is_nil(assigns.counterparty_id),
            do:
              to_form(%{"country" => editing.form["country"]},
                as: "party",
                id: "party-form-#{editing.id}"
              )[:country]
          ),
        only_here:
          to_form(
            %{
              "only_here" => if(assigns.can_record?, do: editing.form["only_here"], else: "true")
            },
            as: "party",
            id: "party-form-#{editing.id}"
          )[:only_here]
      )

    ~H"""
    <form
      id={@dom_id}
      phx-change="edit_change"
      phx-submit="edit_save"
      phx-target={@myself}
      phx-mounted={
        if @new? or @editing.errors[:identifier], do: JS.focus(to: "##{@dom_id}-#{@focus}")
      }
      class="flex flex-col gap-4"
    >
      <p :if={@editing.errors[:base]} role="alert" class="text-sm/snug text-brick-700">
        {@editing.errors[:base]}
      </p>
      <div class="grid gap-4 sm:grid-cols-2">
        <.role_select
          :if={@new?}
          editing={@editing}
          options={@role_options}
          id={@dom_id}
          class="sm:col-span-2"
        />
        <.input
          :if={not @person?}
          id={"#{@dom_id}-name"}
          name="party[name]"
          value={@editing.form["name"]}
          label={
            if @editing.form["field"] == "employee",
              do: gettext("Full name"),
              else: gettext("Name")
          }
          errors={List.wrap(@editing.errors[:name])}
          class={[@country && "sm:col-span-2"]}
          autocomplete="off"
          spellcheck="false"
        />
        <%!-- The country comes before the identifier, which is named after it. --%>
        <div :if={@country}>
          <.label for={@country.id} class="mb-2">
            {pgettext("sales invoice creator", "Country")}
          </.label>
          <.searchable_select
            field={@country}
            options={CountryCodes.country_options()}
            prompt={gettext("Choose a country")}
          />
        </div>
        <div :if={@person?} class="grid grid-cols-2 gap-2">
          <.input
            id={"#{@dom_id}-given-name"}
            name="party[given_name]"
            value={@editing.form["given_name"]}
            label={gettext("First name")}
            errors={List.wrap(@editing.errors[:name])}
            autocomplete="off"
          />
          <.input
            id={"#{@dom_id}-surname"}
            name="party[surname]"
            value={@editing.form["surname"]}
            label={gettext("Last name")}
            autocomplete="off"
          />
        </div>
        <%!-- The buyer's tax ID country stands in the field: its address country may differ. --%>
        <div :if={not (@buyer? and @person?)} class="relative">
          <.input
            id={"#{@dom_id}-identifier"}
            name="party[identifier]"
            value={@editing.form["identifier"]}
            label={
              if @buyer?,
                do: gettext("NIP or tax ID"),
                else: identifier_label(@editing.form["country"])
            }
            errors={List.wrap(@editing.errors[:identifier])}
            input_class={[@tax_id_country && "pr-36"]}
            autocomplete="off"
          />
          <%!-- A label of the field: a click puts the cursor in it, a hover shows a cut name whole. --%>
          <label
            :if={@tax_id_country}
            id={"#{@dom_id}-tax-id-country"}
            for={"#{@dom_id}-identifier"}
            title={CountryCodes.country_name(@tax_id_country)}
            class="absolute top-[2.4rem] right-3 max-w-32 cursor-text truncate text-sm/snug text-grey-600"
          >
            {CountryCodes.flag(@tax_id_country)} {CountryCodes.country_name(@tax_id_country)}
          </label>
        </div>
        <%!-- The hint stays out of the way while the address is typed. --%>
        <div class="group sm:col-span-2">
          <.input
            id={"#{@dom_id}-address"}
            type="textarea"
            name="party[address]"
            value={@editing.form["address"]}
            label={gettext("Address")}
            errors={List.wrap(@editing.errors[:address])}
            rows="2"
            autocomplete="off"
            spellcheck="false"
          />
          <p
            :if={@address_hint?}
            id={"#{@dom_id}-address-hint"}
            class="mt-1 text-sm/snug text-grey-600 group-focus-within:hidden"
          >
            {gettext("The address does not say its country. If it is outside Poland, say so below.")}
          </p>
        </div>
        <%!-- Off by default: the buyer's address is in the country of its tax ID. Answered yes, the
        country of the address is chosen right by the question. --%>
        <div
          :if={@address_country}
          class="grid min-h-8.5 items-center gap-4 sm:col-span-2 sm:grid-cols-2"
        >
          <.switch
            field={@address_country[:different_address_country]}
            label={gettext("Address in a different country?")}
            color="teal"
            class="self-center text-sm/snug"
          />
          <div :if={
            Phoenix.HTML.Form.normalize_value(
              "checkbox",
              @address_country[:different_address_country].value
            )
          }>
            <.searchable_select
              field={@address_country[:address_country]}
              options={CountryCodes.country_options()}
              prompt={gettext("Choose a country")}
              aria-label={gettext("Address country")}
              aria-describedby={@recognized? && "#{@dom_id}-address-country-note"}
              required
            />
            <p
              :if={@recognized?}
              id={"#{@dom_id}-address-country-note"}
              class="mt-1 text-sm/snug text-grey-600"
            >
              {gettext("Recognized from the address")}
            </p>
          </div>
        </div>
        <.role_select
          :if={@role_options != [] and not @new?}
          editing={@editing}
          options={@role_options}
          id={@dom_id}
        />
        <.input
          :if={@editing.form["field"] == "other"}
          id={"#{@dom_id}-role-description"}
          name="party[role_description]"
          value={@editing.form["role_description"]}
          label={gettext("The role in your own words")}
          errors={List.wrap(@editing.errors[:role_description])}
          autocomplete="off"
        />
        <.input
          :if={@editing.form["field"] == "co_buyer"}
          id={"#{@dom_id}-share"}
          name="party[share]"
          value={@editing.form["share"]}
          label={gettext("Share in % (optional)")}
          errors={List.wrap(@editing.errors[:share])}
          autocomplete="off"
        />
      </div>

      <p :if={@new?} class="flex items-center gap-2 text-sm/snug text-grey-700">
        <Lucideicons.info class="size-4 shrink-0" />
        <span>
          <span class="font-medium text-grey-900">{gettext("Only on this invoice.")}</span>
          {gettext("It will not be added to the counterparties.")}
        </span>
      </p>
      <%!-- Off, a save changes the counterparty's card too, after a confirmation. Someone who
      may not change counterparties sees it on and cannot switch it. --%>
      <.switch
        :if={@counterparty_id}
        field={@only_here}
        label={gettext("Changes only on this invoice")}
        color="teal"
        disabled={not @can_record?}
        class="self-start text-sm/snug"
      />

      <div class="flex flex-row flex-wrap items-center justify-between gap-3">
        <div class="flex flex-row flex-wrap items-center gap-x-4 gap-y-2">
          <.button
            :if={not @new?}
            type="button"
            size="small"
            variant="outline"
            phx-click="edit_swap"
            phx-target={@myself}
          >
            <Lucideicons.arrow_right_left /> {gettext("Choose another counterparty")}
          </.button>
          <.link
            :if={@counterparty_id}
            kind="text"
            size="small"
            navigate={ManagementNavigation.counterparty_path(@counterparty_id)}
            target="_blank"
          >
            {gettext("Open the counterparty's card")}
            <Lucideicons.external_link class="size-3.5" />
          </.link>
        </div>
        <%!-- "Next" stays the only solid button of the step. --%>
        <div class="flex flex-row gap-2">
          <.button
            type="button"
            size="small"
            variant="outline"
            phx-click="edit_cancel"
            phx-target={@myself}
          >
            {gettext("Cancel")}
          </.button>
          <.button type="submit" size="small" variant="tertiary">{gettext("Save")}</.button>
        </div>
      </div>
    </form>
    """
  end

  # What the identifier of a party is called in its country, as on the buyer's form: Poland has
  # the NIP or the internal ID, the EU the VAT number, elsewhere a tax identifier.
  defp identifier_label(country) do
    cond do
      polish?(country) -> gettext("NIP or internal ID (IDWew)")
      CountryCodes.eu_country?(country) -> "VAT-EU"
      true -> gettext("Tax identifier")
    end
  end

  # The role of a party: chosen when it is typed by hand, changed when it is edited.
  attr :editing, :map, required: true
  attr :options, :list, required: true
  attr :id, :string, required: true
  attr :class, :string, default: nil

  defp role_select(assigns) do
    ~H"""
    <.input
      type="select"
      id={"#{@id}-field"}
      name="party[field]"
      value={@editing.form["field"]}
      options={@options}
      prompt={gettext("Choose the role")}
      label={gettext("Role on the invoice")}
      errors={List.wrap(@editing.errors[:role])}
      container_class={@class}
    />
    """
  end

  # The picker, the same everywhere: what to pick in one click, the search and the
  # counterparties as the rows of a list. The buyer's rows and the recent invoices go to the
  # wizard, which sets the buyer; a role's rows stay here.
  attr :picker, :map, required: true
  attr :query, :string, required: true
  attr :results, :list, required: true
  attr :recent, :list, default: [], doc: "the invoices to issue alike, for the buyer's picker"
  attr :relations, :list, default: [], doc: "the buyer's remembered parties that fit the slot"
  attr :open, :map, default: nil, doc: "the slot of a role, which may choose among the rare ones"
  attr :rare_options, :list, default: []
  attr :bare?, :boolean, default: false, doc: "no frame of its own"
  attr :cancel?, :boolean, default: false
  attr :myself, :any, required: true

  defp picker(assigns) do
    assigns =
      assign(assigns,
        rare?: assigns.open != nil and assigns.open.field in @rare,
        blank?: String.trim(assigns.query) == ""
      )

    ~H"""
    <div
      id="party-picker"
      class={[
        "col-span-full flex flex-col gap-3",
        not @bare? && "rounded-lg border border-grey-200 p-4"
      ]}
    >
      <div :if={@picker.title} class="flex min-h-7.5 flex-row items-center justify-between gap-3">
        <p class="text-sm font-medium text-grey-700">{@picker.title}</p>
        <.button
          :if={@open || @cancel?}
          type="button"
          size="small"
          variant="outline"
          phx-click="cancel"
          phx-target={@myself}
        >
          {gettext("Cancel")}
        </.button>
      </div>

      <form
        :if={@rare?}
        id="party-slot-role"
        phx-change="slot_role"
        phx-target={@myself}
        class="grid gap-3 sm:grid-cols-2"
      >
        <.input
          type="select"
          id="party-slot-role-field"
          name="id"
          value={Atom.to_string(@open.field)}
          options={@rare_options}
          label={gettext("Role")}
        />
        <.input
          :if={@open.field == :other}
          id="party-slot-role-description"
          name="description"
          value={@open.description}
          label={gettext("The role in your own words")}
          autocomplete="off"
        />
      </form>

      <div :if={@picker.recent? and @recent != [] and @blank?} class="flex flex-col gap-3">
        <p class="text-sm/snug text-grey-600">{gettext("Issue like last time")}</p>
        <div class="grid grid-cols-3 gap-3 max-md:grid-cols-1">
          <.tile
            :for={invoice <- @recent}
            title={recent_title(invoice)}
            identifier={recent_identifier(invoice)}
            note={
              gettext("invoice of %{date}", date: Calendar.strftime(invoice.issue_date, "%d.%m.%Y"))
            }
            phx-click="select_base_invoice"
            phx-value-invoice_id={invoice.id}
          />
        </div>
      </div>

      <div :if={@relations != []} class="flex flex-col gap-3">
        <p class="text-sm/snug text-grey-600">{gettext("Usually with this buyer")}</p>
        <div class="grid grid-cols-3 gap-3 max-md:grid-cols-1">
          <.tile
            :for={relation <- @relations}
            title={relation.party.display_label}
            identifier={known_identifier(relation.party)}
            phx-click="add_relation"
            phx-value-id={relation.id}
            phx-target={@myself}
          />
        </div>
      </div>

      <form id="party-search" phx-change="search" phx-submit="enter" phx-target={@myself}>
        <div class="relative w-full max-w-lg">
          <Lucideicons.search class="absolute inset-y-0 top-0.5 left-3 my-auto size-4 text-grey-900" />
          <.input
            id="party-search-input"
            name="q"
            value={@query}
            placeholder={gettext("Search for a counterparty")}
            aria-label={gettext("Search for a counterparty")}
            input_class="pl-9 bg-grey-100 border min-w-[250px]"
            autocomplete="off"
            phx-debounce="150"
            phx-mounted={JS.focus()}
          />
        </div>
      </form>

      <.counterparty_list
        id="party-results"
        counterparties={@results}
        pick={&pick_attributes(&1, @picker, @myself)}
      >
        <:empty>
          <p class="p-4 text-center text-sm/snug text-grey-600">
            {gettext("No counterparties found.")}
            <span :if={not @picker.buyer?}>
              {gettext("Someone who is not listed can be added with \"Enter the details manually\".")}
            </span>
          </p>
        </:empty>
      </.counterparty_list>
    </div>
    """
  end

  # The wizard sets the buyer; a role's counterparty stays in this component.
  defp pick_attributes(counterparty, %{buyer?: true}, _myself),
    do: ["phx-click": "select_counterparty", "phx-value-counterparty_id": counterparty.id]

  defp pick_attributes(counterparty, _picker, myself),
    do: ["phx-click": "pick", "phx-value-id": counterparty.id, "phx-target": myself]

  defp recent_title(invoice) do
    Enum.join(
      [invoice.buyer_display_name_label | invoice |> named_parties() |> Enum.map(&party_name/1)],
      " + "
    )
  end

  # The identifiers of those the title names, in its order, as the invoice states them. One
  # without an identifier keeps its place, so that each number stays with its name.
  defp recent_identifier(invoice) do
    buyer = %{type: invoice.buyer_type, pesel: invoice.buyer_pesel, tax_id: invoice.buyer_id}
    parties = [buyer | named_parties(invoice)]

    if Enum.any?(parties, &known_identifier/1),
      do: Enum.map_join(parties, " + ", &CounterpartyHelpers.identifier/1)
  end

  # One or two parties fit the tile beside the buyer; more would not be read.
  defp named_parties(%{third_parties: [_, _, _ | _]}), do: []
  defp named_parties(%{third_parties: parties}), do: parties

  # What a click adds, as the tiles of "Add in one click" in the next step.
  attr :title, :string, required: true
  attr :identifier, :string, default: nil
  attr :note, :string, default: nil
  attr :rest, :global, include: ~w(phx-click phx-target phx-value-id phx-value-invoice_id)

  defp tile(assigns) do
    ~H"""
    <.button
      type="button"
      variant="unstyled"
      class="flex min-w-0 cursor-pointer items-center gap-3 rounded-lg border border-teal-200 bg-teal-50 px-4 py-3 text-start transition-colors duration-150 ease-out hover:border-teal-400 hover:bg-teal-100 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring) active:bg-teal-200"
      {@rest}
    >
      <Lucideicons.plus class="size-4 shrink-0 text-teal-700" />
      <span class="flex min-w-0 flex-1 flex-col gap-1.5 self-stretch">
        <span class="line-clamp-2 text-sm/snug font-medium wrap-anywhere text-grey-900">{@title}</span>
        <span
          :if={@identifier || @note}
          class="mt-auto flex flex-col text-sm/snug wrap-anywhere text-grey-600"
        >
          <span :if={@identifier}>{@identifier}</span>
          <span :if={@note}>{@note}</span>
        </span>
      </span>
    </.button>
    """
  end
end
