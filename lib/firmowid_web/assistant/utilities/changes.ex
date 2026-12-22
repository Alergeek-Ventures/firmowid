defmodule FirmowidWeb.Assistant.Utilities.Changes do
  @moduledoc """
  What a proposed write changes, for its approval card: the records it touches and each field
  before and after, read with the user's permissions. Covers the writes whose effect the record
  rows alone do not show.

  A malformed call or a record the user cannot read gives `:error`, a write that changes nothing
  gives `:unchanged`, and one its action rejects gives `:refused` with the action's reason: each
  time the card stays rejectable but not approvable.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Changes.InvalidChanges
  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Ash.Resource.Info
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Assistant
  alias Firmowid.Core
  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Preview
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Ksef.VatRate
  alias Firmowid.Scope
  alias Firmowid.Timetracker.DayWorkplace
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session
  alias FirmowidWeb.Invoicing.Utilities.VatExemption
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  # Session times are shown in the app's default time zone; the assistant has no browser zone.
  @timezone "Europe/Warsaw"

  @entity_kinds %{
    "sales_invoice" => :sales,
    "cost_invoice" => :cost,
    "transaction" => :transaction
  }
  @note_kinds %{
    "update_sales_invoice_internal_note" => :sales,
    "update_cost_invoice_internal_note" => :cost,
    "update_transaction_internal_note" => :transaction
  }
  @categories %{"company" => :company, "taxes" => :taxes, "internal" => :internal}
  @leave_reasons %{"indisposition" => :indisposition, "rest" => :rest, "other" => :other}

  # The tools that skip a record in payment matching or return it there, and what each acts on.
  @skips %{
    "skip_transaction_for_matching" => {:transaction, true},
    "skip_cost_invoice" => {:cost, true},
    "restore_cost_invoice" => {:cost, false},
    "skip_sales_invoice" => {:sales, true},
    "restore_sales_invoice" => {:sales, false}
  }

  @tools Map.keys(@note_kinds) ++
           Map.keys(@skips) ++
           ~w(connect_transaction_salary disconnect_transaction_salary set_analysis_entry_category
              set_analysis_entry_project_tags start_session stop_current_session edit_session add_sessions
              mark_workplace create_leave_request update_profile create_sales_invoice_draft update_sales_invoice_draft
              create_expected_transaction update_expected_transaction
              delete_expected_transaction delete_cost_invoice delete_sales_invoice_draft
              create_sales_invoice_client_link revoke_sales_invoice_client_link sync_bank_account_now
              add_cost_invoice_from_attachment)

  @type record_ref :: {atom(), String.t()}
  @type change :: %{label: String.t(), from: String.t() | nil, to: String.t() | nil}

  @doc "Whether the tool's approval card shows field changes."
  @spec covers?(String.t()) :: boolean()
  def covers?(name), do: name in @tools

  @doc "What cannot be undone after the write, for the tools that delete a record."
  @spec warning(String.t()) :: String.t() | nil
  def warning("delete_expected_transaction"),
    do: gettext("The expected transaction will be deleted for good. This cannot be undone.")

  def warning("delete_cost_invoice"),
    do: gettext("The invoice and its file will be deleted for good, and its payments unlinked. This cannot be undone.")

  def warning("delete_sales_invoice_draft"), do: gettext("The draft will be deleted for good. This cannot be undone.")

  def warning("revoke_sales_invoice_client_link") do
    gettext(
      "The link will stop working for everyone who has it, also in emails already sent and for the invoice's corrections. A link created later will have another address."
    )
  end

  def warning(_name), do: nil

  @doc "Returns the records a covered write touches and its field changes."
  @spec preview(map(), Scope.t()) ::
          {:ok, [record_ref()], [change()]}
          | {:refused, [record_ref()], String.t()}
          | :error
          | :unchanged
  def preview(%{name: name, arguments: arguments}, scope) do
    case preview(name, arguments, scope) do
      {:ok, references, changes} -> {:ok, references, Enum.filter(changes, & &1)}
      failure -> failure
    end
  end

  defp preview(name, %{"id" => id, "input" => %{"internal_note" => note}}, scope) when is_map_key(@note_kinds, name) do
    kind = Map.fetch!(@note_kinds, name)

    with {:ok, note} <- text(note),
         {:ok, record} <- read(kind, id, scope) do
      {:ok, [{kind, id}], [change(gettext("Internal note"), record.internal_note, note)]}
    end
  end

  # The next ones, up to the salaries, build the action's own changeset, so the card shows the values the action casts
  # and tells why it would reject the call.
  defp preview(name, %{"id" => id}, scope) when is_map_key(@skips, name) do
    {kind, skip?} = Map.fetch!(@skips, name)

    with {:ok, record} <- read(kind, id, scope, [:reconciliation_status]) do
      if record.skip_invoicing == skip? do
        unchanged([{kind, id}])
      else
        name
        |> skip_changeset(record, scope)
        |> planned([{kind, id}], [skip_change(record, skip?)])
      end
    end
  end

  defp preview("create_expected_transaction", %{"input" => input}, scope) when is_map(input) do
    changeset = Finances.changeset_to_create_manual_expected_transaction(input, scope: scope)
    planned(changeset, [], expected_changes(nil, changeset))
  end

  defp preview("update_expected_transaction", %{"id" => id, "input" => input}, scope) when is_map(input) do
    with {:ok, expected} <- result(Finances.get_expected_transaction(id, scope: scope)) do
      changeset =
        Finances.changeset_to_update_manual_expected_transaction(expected, input, scope: scope)

      case planned(changeset, [{:expected, id}], expected_changes(expected, changeset)) do
        {:ok, references, []} -> unchanged(references)
        plan -> plan
      end
    end
  end

  defp preview("delete_expected_transaction", %{"id" => id}, scope) do
    with {:ok, expected} <- result(Finances.get_expected_transaction(id, scope: scope)) do
      expected
      |> Finances.changeset_to_destroy_manual_expected_transaction(scope: scope)
      |> planned([{:expected, id}], [])
    end
  end

  defp preview("delete_cost_invoice", %{"id" => id}, scope) do
    with {:ok, invoice} <- read(:cost, id, scope) do
      invoice
      |> Invoicing.changeset_to_destroy_cost_invoice(scope: scope)
      |> planned([{:cost, id}], [])
    end
  end

  defp preview("delete_sales_invoice_draft", %{"id" => id}, scope) do
    with {:ok, invoice} <- read(:sales, id, scope) do
      invoice
      |> Invoicing.changeset_to_discard_sales_invoice_draft(scope: scope)
      |> planned([{:sales, id}], [])
    end
  end

  # A link that exists already is worth approving too: the user asked for its address.
  defp preview("create_sales_invoice_client_link", %{"input" => %{"invoice_id" => id}}, scope) do
    with {:ok, invoice} <- read(:sales, id, scope) do
      if is_nil(invoice.invoice_number) do
        {:refused, [{:sales, id}], gettext("Only an issued invoice can have a client link.")}
      else
        {references, linked?} = client_link(invoice, scope)

        link =
          if linked?,
            do: gettext("The existing link, shown in the chat"),
            else: gettext("A new link. Anyone who has it opens the invoice without signing in.")

        {:ok, references, [change(gettext("Client link"), nil, link)]}
      end
    end
  end

  defp preview("revoke_sales_invoice_client_link", %{"input" => %{"invoice_id" => id}}, scope) do
    with {:ok, invoice} <- read(:sales, id, scope) do
      {references, linked?} = client_link(invoice, scope)

      if linked?,
        do: {:ok, references, [change(gettext("Client link"), gettext("Turned on"), gettext("Turned off"))]},
        else: unchanged(references)
    end
  end

  defp preview("connect_transaction_salary", %{"id" => id, "input" => input}, scope) do
    with %{"salary_month" => month} <- input,
         {:ok, month} <- parse(&Date.from_iso8601/1, month),
         {:ok, transaction} <- read(:transaction, id, scope),
         {:ok, before} <- salary(transaction, scope),
         {:ok, later} <- salary(input, month, scope) do
      {:ok, [{:transaction, id}], [change(gettext("Salary"), before, later)]}
    else
      _invalid -> :error
    end
  end

  defp preview("disconnect_transaction_salary", %{"id" => id}, scope) do
    with {:ok, transaction} <- read(:transaction, id, scope),
         {:ok, before} <- salary(transaction, scope) do
      {:ok, [{:transaction, id}], [change(gettext("Salary"), before, nil)]}
    end
  end

  defp preview("sync_bank_account_now", %{"id" => id}, scope) when is_binary(id) do
    with {:ok, account} <-
           result(Finances.get_bank_account(id, scope: scope, load: [:latest_successful_sync_at])) do
      label = Enum.reject([account.name || account.institution_name, account.iban], &is_nil/1)

      {:ok, [],
       [
         change(gettext("Bank account"), nil, Enum.join(label, " · ")),
         change(
           gettext("Synchronization"),
           time(account.latest_successful_sync_at),
           gettext("now")
         )
       ]}
    end
  end

  defp preview("set_analysis_entry_category", %{"input" => input}, scope) do
    with %{"entity_type" => type, "resource_id" => id, "kind" => kind} <- input,
         {:ok, entity} <- Map.fetch(@entity_kinds, type),
         {:ok, category} <- Map.fetch(@categories, kind),
         {:ok, entry} <- read(entity, id, scope, entity_tags: :tag_definition) do
      {:ok, [{entity, id}], [change(gettext("Category"), tags(entry.entity_tags), category_label(category))]}
    else
      _invalid -> :error
    end
  end

  defp preview("set_analysis_entry_project_tags", %{"input" => input}, scope) do
    with %{"entity_type" => type, "resource_id" => id, "tag_definition_ids" => [_ | _] = tag_ids} <-
           input,
         {:ok, entity} <- Map.fetch(@entity_kinds, type),
         {:ok, entry} <- read(entity, id, scope, entity_tags: :tag_definition),
         {:ok, tags} <- all(tag_ids, &result(TagDefinition.get_tag_definition(&1, scope: scope))) do
      {:ok, [{entity, id}],
       [
         change(
           gettext("Category"),
           tags(entry.entity_tags),
           Enum.map_join(tags, ", ", & &1.name)
         )
       ]}
    else
      _invalid -> :error
    end
  end

  defp preview("start_session", %{"input" => %{"project_id" => project_id} = input}, scope) do
    with {:ok, title} <- text(input["title"]),
         {:ok, remote?} <- boolean(input["is_remote"]),
         {:ok, running} <- result(Session.get_current(scope: scope)) do
      {:ok, [{:project, project_id}],
       [
         running && change(gettext("Running session"), session_label(running), gettext("stopped")),
         change(gettext("Title"), nil, title),
         change(gettext("Start"), nil, gettext("now")),
         remote? && change(gettext("Remote work"), nil, gettext("Yes"))
       ]}
    end
  end

  defp preview("stop_current_session", _arguments, scope) do
    case result(Session.get_current(scope: scope)) do
      {:ok, %Session{} = session} ->
        {:ok, [{:session, session.id}], [change(gettext("End"), nil, gettext("now"))]}

      _none ->
        :error
    end
  end

  defp preview("edit_session", %{"input" => %{"id" => id} = input}, scope) do
    with {:ok, title} <- text(input["title"]),
         {:ok, session} <- result(Session.current_session(id, scope: scope, load: [:project])),
         {:ok, start} <- optional(input["start_datetime"], &datetime/1),
         {:ok, finish} <- optional(input["end_datetime"], &datetime/1),
         {:ok, project} <- optional(input["project_id"], &result(Project.get(&1, scope: scope))),
         {:ok, remote?} <- boolean(input["is_remote"]) do
      {:ok, [{:session, id}],
       [
         title && change(gettext("Title"), session.title, title),
         start && change(gettext("Start"), time(session.start_datetime), time(start)),
         finish && change(gettext("End"), time(session.end_datetime), time(finish)),
         project &&
           change(gettext("Project"), session.project && session.project.name, project.name),
         is_boolean(remote?) &&
           change(gettext("Remote work"), yes_no(session.is_remote), yes_no(remote?))
       ]}
    end
  end

  defp preview("add_sessions", %{"input" => %{"sessions" => [_ | _] = sessions}}, scope) do
    with {:ok, changes} <- all(sessions, &added_session(&1, scope)) do
      {:ok, [], List.flatten(changes)}
    end
  end

  defp preview("mark_workplace", %{"input" => input}, scope) do
    with %{"date" => date, "is_remote" => remote} <- input,
         {:ok, date} <- parse(&Date.from_iso8601/1, date),
         {:ok, remote?} when is_boolean(remote?) <- boolean(remote),
         {:ok, marked} <- result(DayWorkplace.get_current(date, scope: scope)) do
      {:ok, [],
       [
         change(gettext("Date"), nil, date(date)),
         change(
           gettext("Workplace"),
           marked && workplace_label(marked.is_remote),
           workplace_label(remote?)
         )
       ]}
    else
      _invalid -> :error
    end
  end

  defp preview("create_leave_request", %{"input" => input}, _scope) do
    with %{"starts_on" => starts_on, "ends_on" => ends_on, "reason" => reason} <- input,
         {:ok, starts_on} <- parse(&Date.from_iso8601/1, starts_on),
         {:ok, ends_on} <- parse(&Date.from_iso8601/1, ends_on),
         {:ok, reason} <- Map.fetch(@leave_reasons, reason),
         {:ok, note} <- text(input["note"]) do
      {:ok, [],
       [
         change(gettext("Period"), nil, "#{date(starts_on)}–#{date(ends_on)}"),
         change(gettext("Leave type"), nil, LeavePresentation.reason_label(reason)),
         change(gettext("Note"), nil, note)
       ]}
    else
      _invalid -> :error
    end
  end

  # The member is read again: the actor's was loaded at mount, before earlier approved changes.
  defp preview("update_profile", %{"input" => input}, scope) when is_map(input) do
    with {:ok, same?} <- boolean(input["is_same_correspondence_address"]),
         {:ok, _texts} <-
           all(Map.values(Map.delete(input, "is_same_correspondence_address")), &text/1),
         {:ok, user} <-
           result(Core.get_org_user(%{id: scope.actor.id}, scope: scope, load: [:member])) do
      input = Map.put(input, "is_same_correspondence_address", same?)

      changes =
        for {field, label} <- profile_fields(),
            value = input[Atom.to_string(field)],
            not is_nil(value),
            do:
              change(
                label,
                profile_value(field, Map.get(user.member, field)),
                profile_value(field, value)
              )

      changes =
        changes
        |> clear_correspondence_address(same?, user.member)
        |> Enum.reject(&(&1.from == &1.to))

      if changes == [], do: :unchanged, else: {:ok, [], changes}
    end
  end

  defp preview("create_sales_invoice_draft", %{"input" => input}, scope) when is_map(input) do
    with {:ok, invoice} <- invoice_input(input),
         # Skipping the draft in matching has no row on the card, so it cannot be approved.
         {:ok, draft} <-
           result(Invoicing.preview_sales_invoice(%{invoice: invoice}, scope: scope)) do
      if draft.skip_invoicing,
        do: :error,
        else: {:ok, counterparty_reference(nil, draft), invoice_changes(nil, draft)}
    end
  end

  defp preview("update_sales_invoice_draft", %{"id" => id, "input" => input}, scope) when is_map(input) do
    with {:ok, invoice} <- invoice_input(input),
         {:ok, saved} <-
           result(
             Invoicing.get_sales_invoice(id,
               scope: scope,
               load: [
                 sales_invoice_items: [],
                 settlement_entries: [],
                 third_parties: [],
                 counterparty: [:display_label]
               ]
             )
           ),
         {:ok, revised} <-
           result(Invoicing.preview_sales_invoice(%{invoice_id: id, invoice: invoice}, scope: scope)),
         {:ok, unlinked} <- unlinked_counterparty(saved, revised) do
      references = counterparty_reference(saved, revised)
      changes = unlinked ++ invoice_changes(saved, revised)

      cond do
        # Compared on every reviewed field, not only those the card shows.
        snapshot(saved) == snapshot(revised) -> :unchanged
        # A revision whose only effect has no row on the card would be approved unseen.
        changes == [] and references == [] -> :error
        true -> {:ok, [{:sales, id} | references], changes}
      end
    end
  end

  defp preview("add_cost_invoice_from_attachment", %{"input" => %{"attachment_id" => id} = input}, scope) do
    with {:ok, attachment} <- result(Assistant.get_attachment(id, scope: scope)),
         {:ok, transaction} <- optional(input["transaction_id"], &read(:transaction, &1, scope)) do
      {:ok, if(transaction, do: [{:transaction, transaction.id}], else: []),
       [
         change(gettext("File"), nil, attachment.file_name),
         transaction &&
           change(gettext("Transfer"), nil, gettext("linked if the invoice matches it"))
       ]}
    end
  end

  defp preview(_name, _arguments, _scope), do: :error

  defp skip_changeset("skip_transaction_for_matching", transaction, scope),
    do: Finances.changeset_to_skip_transaction_for_matching(transaction, scope: scope)

  defp skip_changeset("skip_cost_invoice", invoice, scope),
    do: Invoicing.changeset_to_skip_cost_invoice(invoice, scope: scope)

  defp skip_changeset("restore_cost_invoice", invoice, scope),
    do: Invoicing.changeset_to_restore_cost_invoice(invoice, scope: scope)

  defp skip_changeset("skip_sales_invoice", invoice, scope),
    do: Invoicing.changeset_to_skip_sales_invoice(invoice, scope: scope)

  defp skip_changeset("restore_sales_invoice", invoice, scope),
    do: Invoicing.changeset_to_restore_sales_invoice(invoice, scope: scope)

  # A correction shares the link of the invoice it corrects, so its card names that invoice too.
  defp client_link(invoice, scope) do
    root = SalesInvoiceChain.root_invoice(invoice, scope: scope)
    {Enum.uniq([{:sales, invoice.id}, {:sales, root.id}]), not is_nil(root.share_token)}
  end

  defp skip_change(record, skip?) do
    current =
      if record.reconciliation_status == :matched,
        do: gettext("Matched with a payment"),
        else: gettext("Waiting for a match")

    skipped = gettext("Skipped in matching")

    if skip?,
      do: change(gettext("Matching"), current, skipped),
      else: change(gettext("Matching"), skipped, current)
  end

  # Keeps the record on the card, so that a plan of several calls shows which one is needless.
  defp unchanged(references), do: {:refused, references, gettext("This changes nothing. Reject the plan.")}

  defp planned(%{valid?: true}, references, changes), do: {:ok, references, changes}

  # Only the action's own validations explain themselves to the user; an error about a value the
  # call sent means a malformed call.
  defp planned(%{errors: errors, params: params}, references, _changes) do
    case Enum.find(errors, &refusal?(&1, params)) do
      nil -> :error
      %{message: message} -> {:refused, references, Gettext.gettext(Firmowid.Gettext, message)}
    end
  end

  defp refusal?(%InvalidChanges{}, _params), do: true

  defp refusal?(%InvalidAttribute{field: field}, params),
    do: not (is_map_key(params, field) or is_map_key(params, to_string(field)))

  defp refusal?(_error, _params), do: false

  defp expected_changes(saved, changeset) do
    [
      {:date, gettext("Date"), &date/1},
      {:amount, gettext("Amount"), &to_string/1},
      {:counterparty_name, gettext("Counterparty"), & &1},
      {:description, gettext("Description"), & &1}
    ]
    |> Enum.map(fn {field, label, show} ->
      show = &(&1 && show.(&1))
      later = Ash.Changeset.get_attribute(changeset, field)

      change(label, saved && show.(Map.fetch!(saved, field)), show.(later))
    end)
    |> Enum.reject(&(&1.from == &1.to))
  end

  defp change(label, from, to), do: %{label: label, from: blank(from), to: blank(to)}

  defp blank(value) when value in [nil, ""], do: nil
  defp blank(value), do: value

  # An unreadable or missing record makes the plan unavailable; other failures are bugs.
  defp result({:ok, value}), do: {:ok, value}
  defp result({:error, %Forbidden{}}), do: :error
  defp result({:error, %Invalid{}}), do: :error
  defp result({:error, error}), do: raise(Ash.Error.to_error_class(error))

  defp read(kind, id, scope, loads \\ []) do
    read =
      case kind do
        :sales -> &Invoicing.list_sales_invoices/2
        :cost -> &Invoicing.list_cost_invoices/2
        :transaction -> &Finances.list_transactions/2
      end

    case result(read.(%{ids: [id]}, scope: scope, page: false, load: loads)) do
      {:ok, [record]} -> {:ok, record}
      _missing -> :error
    end
  end

  defp parse(parse, value) when is_binary(value) do
    case parse.(value) do
      {:ok, parsed} -> {:ok, parsed}
      {:ok, parsed, _offset} -> {:ok, parsed}
      {:error, _reason} -> :error
    end
  end

  defp parse(_parse, _value), do: :error

  # A tool argument the card shows as text; any other JSON value makes the card unavailable
  # instead of failing to render.
  defp text(value) when is_nil(value) or is_binary(value), do: {:ok, value}
  defp text(_value), do: :error

  defp optional(nil, _fun), do: {:ok, nil}
  defp optional(value, fun), do: fun.(value)

  defp all(values, fun) do
    Enum.reduce_while(values, {:ok, []}, fn value, {:ok, acc} ->
      case fun.(value) do
        {:ok, result} -> {:cont, {:ok, acc ++ [result]}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp salary(%{salary_member_id: nil}, _scope), do: {:ok, nil}

  defp salary(%{salary_member_id: member_id, salary_month: month}, scope) when is_binary(member_id),
    do: salary(member_id, month, scope)

  defp salary(input, month, scope) when is_map(input) do
    cond do
      is_binary(input["salary_member_id"]) ->
        salary(input["salary_member_id"], month, scope)

      is_binary(input["salary_user_id"]) ->
        salary_from_account(input["salary_user_id"], month, scope)

      true ->
        :error
    end
  end

  defp salary(member_id, month, scope) do
    with {:ok, member} <- result(Core.get_member(member_id, scope: scope, load: [:display_name])) do
      {:ok, salary_label(member.display_name, month)}
    end
  end

  defp salary_from_account(user_id, month, scope) do
    with {:ok, user} <-
           result(Core.get_org_user(%{id: user_id}, scope: scope, load: [member: :display_name])) do
      {:ok, salary_label(user.member.display_name, month)}
    end
  end

  defp salary_label(employee, month) do
    gettext("%{employee} · %{month}",
      employee: employee,
      month: Calendar.strftime(month, "%m.%Y")
    )
  end

  defp tags([]), do: nil

  defp tags(tags) do
    Enum.map_join(tags, ", ", fn
      %{kind: :project, tag_definition: %{name: name}} -> name
      %{kind: kind} -> category_label(kind)
    end)
  end

  defp category_label(:company), do: gettext("Company")
  defp category_label(:taxes), do: gettext("Taxes")
  defp category_label(:internal), do: gettext("Omitted")

  defp session_label(session) do
    [session.project && session.project.name, session.title]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp added_session(session, scope) do
    with %{"project_id" => project_id, "start_datetime" => from, "end_datetime" => to} <- session,
         {:ok, from} <- datetime(from),
         {:ok, to} <- datetime(to),
         {:ok, title} <- text(session["title"]),
         {:ok, remote?} <- boolean(session["is_remote"]),
         {:ok, project} <- result(Project.get(project_id, scope: scope)) do
      {:ok,
       [
         change(
           project.name,
           nil,
           gettext("%{date}, %{from}–%{to} · %{title}",
             date: Calendar.strftime(local(from), "%d.%m.%Y"),
             from: Calendar.strftime(local(from), "%H:%M"),
             to: Calendar.strftime(local(to), "%H:%M"),
             title: title
           )
         ),
         remote? && change(gettext("Remote work"), nil, gettext("Yes"))
       ]}
    else
      _invalid -> :error
    end
  end

  defp datetime(value), do: parse(&DateTime.from_iso8601/1, value)

  # Read as the action casts a boolean argument (Ash.Type.Boolean): "true" and "1" are true too; a
  # value it rejects makes the card unavailable rather than show a guess.
  defp boolean(value), do: Ecto.Type.cast(:boolean, value)

  defp local(datetime), do: DateTime.shift_zone!(datetime, @timezone)

  defp time(nil), do: nil
  defp time(datetime), do: Calendar.strftime(local(datetime), "%d.%m.%Y %H:%M")

  defp date(date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp workplace_label(true), do: pgettext("workplace", "Remotely")
  defp workplace_label(false), do: pgettext("workplace", "In the office")

  defp yes_no(true), do: gettext("Yes")
  defp yes_no(_value), do: gettext("No")

  defp profile_fields do
    [
      name: gettext("Full name"),
      phone: gettext("Phone"),
      slack_url: gettext("Slack"),
      bank_account_number: gettext("Bank account number"),
      birthday: gettext("Birthday"),
      birthday_visibility: gettext("Birthday visibility"),
      residence_address: gettext("Residence address"),
      correspondence_address: gettext("Correspondence address"),
      is_same_correspondence_address: gettext("Same correspondence address")
    ]
  end

  # The action clears the correspondence address when it is the same as the residence one,
  # whatever address the call carries.
  defp clear_correspondence_address(changes, true, member) do
    label = profile_fields()[:correspondence_address]

    Enum.reject(changes, &(&1.label == label)) ++
      [change(label, member.correspondence_address, nil)]
  end

  defp clear_correspondence_address(changes, _same?, _member), do: changes

  defp profile_value(_field, nil), do: nil
  defp profile_value(:birthday, %Date{} = birthday), do: date(birthday)
  defp profile_value(:birthday, birthday), do: birthday
  defp profile_value(:is_same_correspondence_address, value), do: yes_no(value)
  # The number as the profile action stores it.
  defp profile_value(:bank_account_number, value), do: ValidateIban.with_polish_prefix(value)

  defp profile_value(:birthday_visibility, value) do
    case to_string(value) do
      "not_shared" -> gettext("Not shared")
      "day_with_month" -> gettext("Day and month")
      _full_date -> gettext("Full date")
    end
  end

  defp profile_value(_field, value), do: value

  # The draft actions take the invoice as fields beside an `input` (InvoiceInput) that
  # `ApplyInvoiceInput` applies over them; the preview takes the same invoice as one InvoiceInput.
  # The two levels are merged the way the action applies them: the inner value wins, except that
  # a null on a field with a default leaves the outer one. An inner input that is not a map (the
  # action also decodes a JSON string) makes the card unavailable.
  defp invoice_input(%{"input" => inner} = input) when is_map(inner) do
    merged =
      Map.merge(Map.delete(input, "input"), inner, fn field, outer, inner ->
        if is_nil(inner) and defaulted?(field), do: outer, else: inner
      end)

    {:ok, merged}
  end

  defp invoice_input(%{"input" => inner}) when not is_nil(inner), do: :error
  defp invoice_input(input), do: {:ok, Map.delete(input, "input")}

  defp defaulted?(field), do: match?(%{default: default} when not is_nil(default), Info.attribute(SalesInvoice, field))

  # A draft is compared by the fields it writes that decide who is invoiced, for what and how
  # they pay.
  defp invoice_changes(saved, revised) do
    # An invoice paid on issue has no due date. An advance invoice's sale date is the day the
    # payment arrived; a VAT invoice states that day apart.
    paid? = revised.is_paid_on_issue == true
    advance? = revised.ksef_invoice_kind == :advance

    [
      {gettext("Invoice type"), &invoice_type(&1.invoice_type)},
      {gettext("Advance invoice"), &flag(&1.ksef_invoice_kind == :advance)},
      {gettext("Seller"), & &1.seller_display_name},
      {gettext("Buyer type"), &buyer_type(&1.buyer_type)},
      {gettext("Buyer"), & &1.buyer_full_name},
      {gettext("First name"), & &1.buyer_given_name},
      {gettext("Last name"), & &1.buyer_surname},
      {gettext("Display name"), & &1.buyer_display_name},
      {pgettext("sales invoice creator", "Identifier"), & &1.buyer_id},
      {gettext("PESEL"), & &1.buyer_pesel},
      {gettext("Address"), & &1.buyer_address},
      {pgettext("sales invoice creator", "Country"), & &1.buyer_country},
      {gettext("Address country"), & &1.buyer_address_country},
      {gettext("Tax ID other than an EU VAT number"), &flag(&1.buyer_other_tax_id)},
      {gettext("Correspondence address"), & &1.buyer_mail_address},
      {gettext("Correspondence country"), & &1.buyer_mail_country},
      {gettext("Different correspondence address"), &flag(&1.buyer_is_different_mail_address)},
      {gettext("Email"), & &1.buyer_email},
      {gettext("Phone"), & &1.buyer_phone},
      {gettext("Description"), & &1.buyer_description},
      {gettext("Issue date"), &(&1.issue_date && date(&1.issue_date))},
      {if(advance?, do: gettext("Payment date"), else: gettext("Sale date")), &(&1.sale_date && date(&1.sale_date))},
      not paid? && {gettext("Due date"), &(&1.due_date && date(&1.due_date))},
      {gettext("Payment date"), &(&1.paid_on && date(&1.paid_on))},
      {gettext("Payment method"), &payment_method(&1.payment_method)},
      {gettext("Bank account number"), & &1.seller_account_number},
      {gettext("Cash accounting"), &flag(&1.is_cash_account)},
      {gettext("Reverse charge"), &flag(&1.is_reverse_charge)},
      {gettext("VAT exemption"), &(&1.vat_exemption_type && VatExemption.label(&1.vat_exemption_type))},
      {gettext("Exemption basis"), & &1.vat_exemption_basis},
      {gettext("Invoice note"), & &1.invoice_note},
      {gettext("Third parties"), &third_parties(&1.third_parties)},
      {gettext("Internal note"), & &1.internal_note},
      {gettext("Email the invoice to the counterparty after receiving the KSeF number"), &flag(&1.should_send_emails)}
    ]
    |> Enum.filter(& &1)
    |> Enum.map(fn {label, value} ->
      {label, saved && blank(value.(saved)), blank(value.(revised))}
    end)
    |> Enum.reject(fn {_label, before, later} -> before == later end)
    |> Enum.map(fn {label, before, later} -> change(label, before, later) end)
    |> Kernel.++(item_changes(saved, revised))
  end

  # Every field the review compares, so a revision changing any of them shows on the card.
  defp third_parties(parties) do
    Enum.map_join(parties, "; ", fn party ->
      name =
        if party.type == :individual,
          do: Enum.join(Enum.reject([party.given_name, party.surname], &is_nil/1), " "),
          else: party.full_name

      details =
        [
          name,
          party.internal_id,
          party.tax_id,
          party.country,
          party.share && "#{party.share |> Decimal.normalize() |> Decimal.to_string(:normal)} %",
          party.role_description,
          party.address,
          party.mail_address,
          party.mail_country,
          party.email,
          party.send_email && gettext("Gets the invoice by e-mail"),
          party.phone,
          party.customer_number,
          party.account_number,
          party.account_swift,
          party.bank_name
        ]
        |> Enum.reject(&(&1 in [nil, false, ""]))
        |> Enum.join(", ")

      "#{ThirdPartyRole.label(party.role)}: #{details}"
    end)
  end

  defp item_changes(saved, revised) do
    Enum.filter(
      [
        not same_items?(saved, revised) &&
          change(gettext("Items"), saved && items(saved), items(revised)),
        (is_nil(saved) or vat_rates(saved) != vat_rates(revised)) &&
          change(gettext("VAT"), saved && vat_rates(saved), vat_rates(revised))
      ],
      & &1
    )
  end

  # A linked counterparty is shown as its record when the call sets or changes it.
  defp counterparty_reference(saved, %{counterparty_id: id}) when is_binary(id) do
    if saved && saved.counterparty_id == id, do: [], else: [{:counterparty, id}]
  end

  defp counterparty_reference(_saved, _revised), do: []

  # Unlinking leaves no record to show, so the unlinked counterparty is a row; one the user cannot
  # read makes the card unavailable.
  defp unlinked_counterparty(%{counterparty_id: id} = saved, %{counterparty_id: nil}) when is_binary(id) do
    case saved.counterparty do
      %{display_label: label} -> {:ok, [change(gettext("Counterparty"), label, nil)]}
      nil -> :error
    end
  end

  defp unlinked_counterparty(_saved, _revised), do: {:ok, []}

  defp payment_method(nil), do: nil
  defp payment_method(:transfer), do: gettext("Transfer")
  defp payment_method(:cash), do: gettext("Cash")
  defp payment_method(:card), do: gettext("Card")
  defp payment_method(method), do: Atom.to_string(method)

  # Both types allow nil, like the payment method above.
  defp invoice_type(nil), do: nil
  defp invoice_type(:poland), do: gettext("Domestic invoice")
  defp invoice_type(:foreign), do: gettext("Foreign invoice")

  defp buyer_type(nil), do: nil
  defp buyer_type(:company), do: gettext("Company or organization")
  defp buyer_type(:individual), do: gettext("Private individual")

  defp flag(true), do: gettext("Yes")
  defp flag(_value), do: nil

  # Every field a revision can write, plus the reviewed ones it refreshes. Decimals compare by
  # value: a saved 1.0 is the proposed 1.
  defp snapshot(invoice) do
    invoice
    |> Preview.review_snapshot()
    |> Map.merge(Map.take(invoice, Info.action(SalesInvoice, :revise).accept))
    |> Map.update!(:items, fn items ->
      Enum.map(items, &Map.new(&1, fn {key, value} -> {key, normalize(value)} end))
    end)
  end

  defp normalize(%Decimal{} = value), do: Decimal.normalize(value)
  defp normalize(value), do: value

  # Quantities and prices are compared as numbers: a saved 1.0 is the proposed 1.
  defp same_items?(nil, _revised), do: false

  defp same_items?(saved, revised) do
    length(saved.sales_invoice_items) == length(revised.sales_invoice_items) and
      Enum.all?(Enum.zip(saved.sales_invoice_items, revised.sales_invoice_items), fn {before, later} ->
        same_item?(before, later)
      end) and saved.currency == revised.currency
  end

  defp same_item?(before, later) do
    before.name == later.name and before.unit == later.unit and
      Decimal.eq?(before.quantity, later.quantity) and
      Decimal.eq?(before.unit_price, later.unit_price) and
      Decimal.eq?(before.discount || Decimal.new(0), later.discount || Decimal.new(0)) and
      before.vat_rate == later.vat_rate and same_markers?(before, later)
  end

  defp same_markers?(before, later) do
    before.gtu == later.gtu and before.annex_15 == later.annex_15
  end

  defp vat_rates(invoice), do: Enum.map_join(invoice.sales_invoice_items, "; ", &VatRate.label(&1.vat_rate))

  defp items(invoice) do
    Enum.map_join(invoice.sales_invoice_items, "; ", fn item ->
      line =
        gettext("%{name} · %{quantity} %{unit} × %{price} net",
          name: item.name,
          quantity: item.quantity,
          unit: item.unit,
          price: Money.new(invoice.currency, item.unit_price)
        )

      # The goods and services group is a KSeF code (GTU_01 to GTU_13), shown as it is sent.
      if item.gtu, do: "#{line} · #{item.gtu}", else: line
    end)
  end
end
