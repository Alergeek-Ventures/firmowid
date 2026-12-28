defmodule FirmowidWeb.Assistant.Utilities.Presentation do
  @moduledoc "Readable chat turns and authorized record previews for assistant decisions."
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias AshAi.ChatUI.Tools
  alias Firmowid.Assistant
  alias Firmowid.Assistant.Chart
  alias Firmowid.Assistant.InvoiceCard
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Assistant.Transcript
  alias Firmowid.Core
  alias Firmowid.Core.UserRole
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Services.CostInvoicePdf
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session
  alias FirmowidUI.Invoicing.Issuance
  alias FirmowidWeb.Assistant.Utilities.Changes
  alias FirmowidWeb.Assistant.Utilities.PaymentSteps
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias FirmowidWeb.Invoicing.Utilities.ThirdPartyRoles
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation

  require Ash.Query

  # The kind of document each preview prepares.
  @invoice_previews %{
    "preview_sales_invoice" => :invoice,
    "preview_sales_invoice_correction" => :correction,
    "preview_pro_forma" => :pro_forma
  }
  @invite_tool "create_organization_invite"
  @expected_tools ~w(connect_expected_transaction_transactions disconnect_expected_transaction_transactions)

  @doc """
  Returns the same contextual prompt keys and text for display and submission. They all ask about
  payments, costs or analysis, so a role without access to those gets none.
  """
  @spec suggestions(map() | nil, UserRole.t()) :: [{String.t(), String.t()}]
  def suggestions(subject, role) do
    if UserRole.at_least?(role, :invoicing), do: suggestions(subject), else: []
  end

  defp suggestions(%{type: "transaction"}) do
    [
      {"previous_month", gettext("This transaction paid several invoices from the previous month")},
      {"bulk_payment", gettext("This was a bulk payment for several documents")},
      {"different_name", gettext("The counterparty may appear under a different name on the invoices")}
    ]
  end

  defp suggestions(%{type: type}) when type in ["sales_invoice", "cost_invoice"] do
    [
      {"previous_month", gettext("This invoice covers all transactions from the previous month")},
      {"different_name", gettext("The transaction for this invoice has a different counterparty name")},
      {"late_payment", gettext("The payment was made much later than the invoice was issued")}
    ]
  end

  defp suggestions(%{type: type}) when type in ["employee", "project"], do: []

  defp suggestions(%{type: "analysis", view: "summary"}) do
    [
      {"largest_costs", gettext("What takes the most of my money?")},
      {"cut_costs", gettext("Where could I spend less?")},
      {"unusual_costs", gettext("Which costs differ from the usual?")}
    ]
  end

  defp suggestions(%{type: "analysis", view: "trends"}) do
    [
      {"weakest_month", gettext("Which month was the weakest and why?")},
      {"direction", gettext("Is my result getting better month by month?")},
      {"recent_change", gettext("What changed in the last three months?")}
    ]
  end

  defp suggestions(%{type: "analysis", view: "projects"}) do
    [
      {"best_project", gettext("Which project earns the most for an hour of work?")},
      {"losing_projects", gettext("Which projects lose money and why?")},
      {"shared_costs", gettext("How do shared costs change the projects' results?")}
    ]
  end

  # Fixed scenarios the current tools answer.
  defp suggestions(nil) do
    for tile <- all_tiles(), do: {tile.key, tile.question}
  end

  @doc """
  Returns the empty screen's suggestion tiles: a question, one line of context and the prompt sent.
  All of them ask about payments, costs or projects, so a role without access to those gets none.
  """
  @spec tiles(UserRole.t()) :: [
          %{key: String.t(), title: String.t(), context: String.t(), question: String.t()}
        ]
  def tiles(role), do: if(UserRole.at_least?(role, :invoicing), do: all_tiles(), else: [])

  defp all_tiles do
    [
      %{
        key: "overdue",
        title: gettext("Show overdue sales invoices."),
        context: gettext("Unpaid, oldest first"),
        question:
          gettext("Show unpaid sales invoices past their due date, oldest first, with how many days each is overdue.")
      },
      %{
        key: "accountant",
        title: gettext("Which transfers will the accountant ask about?"),
        context: gettext("Payments without a cost invoice"),
        question: gettext("Find outgoing transfers from the last three months that have no cost invoice.")
      },
      %{
        key: "fixed_costs",
        title: gettext("How have fixed costs changed?"),
        context: gettext("The last three months by category"),
        question: gettext("Compare fixed costs from the last three months by category and tell me what went up.")
      },
      %{
        key: "projects",
        title: gettext("Which projects earn money and which lose it?"),
        context: gettext("Revenue against team costs"),
        question: gettext("Compare revenue and team costs per project over the last three months.")
      }
    ]
  end

  @doc "Names conversation status consistently in history and live announcements."
  @spec status_label(atom()) :: String.t()
  def status_label(:running), do: gettext("Assistant is working on your request.")

  def status_label(:awaiting_approval), do: gettext("The changes are ready. Waiting for your decision.")

  def status_label(:failed), do: gettext("The response was interrupted.")
  def status_label(:idle), do: gettext("Assistant is ready.")

  @doc "Explains an interrupted response or a rejected action without leaking backend details."
  @spec failure_message(String.t()) :: String.t()
  def failure_message("access_revoked"), do: gettext("Your access changed. Refresh the page before continuing.")

  def failure_message(_code),
    do:
      gettext("Some changes may already have been saved. Ask me to check the current state before proposing new changes.")

  @doc "Projects the canonical transcript, excluding provider reasoning."
  @spec turns(map()) :: [map()]
  def turns(conversation) do
    conversation.messages
    |> Enum.chunk_by(&(&1.role == :user))
    |> Enum.flat_map(fn
      [%{role: :user} | _] = messages ->
        Enum.map(
          messages,
          &%{
            "role" => "user",
            "text" => AshAi.Transcript.text(&1.parts),
            "files" => &1.parts |> Transcript.files() |> Enum.map(fn {_id, name} -> name end)
          }
        )

      messages ->
        [%{"role" => "assistant", "parts" => Enum.flat_map(messages, & &1.parts)}]
    end)
    |> Enum.with_index()
    |> Enum.map(fn {turn, index} -> turn(turn, "assistant-turn-#{conversation.id}-#{index}") end)
  end

  defp turn(%{"role" => "user", "text" => text, "files" => files}, id) do
    %{id: id, role: :user, text: text, files: files}
  end

  defp turn(%{"role" => "assistant", "parts" => parts}, id) do
    calls = Enum.filter(parts, &(&1["type"] == "tool_call"))
    results = Enum.filter(parts, &(&1["type"] == "tool_result"))
    {:ok, normalized} = Tools.extract(%{tool_calls: calls, tool_results: results})
    results_by_id = Map.new(normalized.tool_results, &{&1.id, &1})

    text = parts |> Enum.map(&said/1) |> Enum.reject(&is_nil/1) |> Enum.join("\n\n")

    tools =
      Enum.map(normalized.tool_calls, fn call ->
        result = Map.get(results_by_id, call.id)
        payload = if result, do: decode_content(result.content)

        %{
          id: call.id,
          name: call.name,
          arguments: call.arguments,
          label: script_title(call) || tool_label(call.name),
          status: result_status(result, payload),
          summary: result_summary(payload),
          count: result_count(payload),
          record_id: if(is_map(payload), do: payload["id"])
        }
      end)

    %{
      id: id,
      role: :assistant,
      text: text,
      blocks: blocks(text, id),
      tools: tools,
      steps: steps(tools),
      invoices:
        for(
          %{name: name, status: :done} = tool <- tools,
          is_map_key(@invoice_previews, name),
          do: tool.id
        ),
      charts:
        for(
          %{status: :done} = tool <- tools,
          tool.name == Chart.name(),
          {:ok, chart} <- [Chart.parse(tool.arguments)],
          do: {tool.id, chart}
        ),
      documents: for(%{status: :done} = tool <- tools, tool.name == InvoiceCard.name(), do: tool.id),
      invites: for(%{name: @invite_tool, status: :done} = tool <- tools, do: tool.id)
    }
  end

  # What the assistant tells the user, also when a proposed change carries it.
  defp said(%{"type" => "text", "text" => text}), do: text
  defp said(part), do: Transcript.explanation(part)

  @doc """
  Returns the invoice, correction and pro forma previews the transcript shows as invoice cards, keyed by
  tool call: each previewed call becomes one confirmation.
  """
  @spec invoice_previews([map()]) :: [
          %{id: String.t(), kind: Issuance.kind(), arguments: map()}
        ]
  def invoice_previews(turns) do
    for %{role: :assistant, tools: tools} <- turns,
        %{name: name, status: :done} = tool <- tools,
        is_map_key(@invoice_previews, name) do
      %{id: tool.id, kind: @invoice_previews[name], arguments: tool.arguments}
    end
  end

  @doc """
  Returns the existing invoices the assistant showed, keyed by tool call, read with the user's
  scope: one the user may not see, or no longer exists, is left out and gets no card.
  """
  @spec documents([map()], Scope.t()) :: %{String.t() => map()}
  def documents(turns, scope) do
    shown =
      for %{role: :assistant, tools: tools} <- turns,
          %{status: :done, arguments: %{"kind" => kind, "id" => id}} = tool <- tools,
          tool.name == InvoiceCard.name(),
          # The model may write the id in capitals; the invoice's own id is in lower case.
          do: {tool.id, if(kind == "cost", do: :cost, else: :sales), String.downcase(id)}

    documents =
      shown
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 2))
      |> Enum.flat_map(fn {kind, ids} ->
        for invoice <- read_documents(kind, Enum.uniq(ids), scope),
            do: {{kind, invoice.id}, Map.merge(record(kind, invoice), document(kind, invoice))}
      end)
      |> Map.new()

    for {call_id, kind, id} <- shown,
        document = documents[{kind, id}],
        into: %{},
        do: {call_id, document}
  end

  defp read_documents(:sales, ids, scope), do: read_records(:sales, ids, scope)

  defp read_documents(:cost, ids, scope), do: :cost |> read_records(ids, scope) |> Ash.load!(:blob, scope: scope)

  # The internal note stays out: a file taken from a conversation may be passed on, and the
  # invoice's page offers the PDF with it.
  defp document(:sales, invoice) do
    %{
      format: :pdf,
      preview_url: Navigation.pdf_download_path(Navigation.sales_invoice_pdf_preview_path(invoice.id), false),
      download_url: Navigation.sales_invoice_pdf_download_path(invoice, false)
    }
  end

  # A photographed invoice has no PDF: its page shows and downloads the photo itself too.
  defp document(:cost, invoice) do
    case CostInvoicePdf.format(invoice) do
      :none ->
        %{format: :none, preview_url: nil, download_url: nil}

      format ->
        %{
          format: format,
          preview_url: Navigation.pdf_download_path(Navigation.cost_invoice_pdf_preview_path(invoice), false),
          download_url: Navigation.cost_invoice_pdf_download_path(invoice, false)
        }
    end
  end

  @doc """
  Returns the invitations created in the conversation, keyed by tool call. The tool's result, which
  the model reads and the conversation keeps, has no code; it is read here for the page alone, with
  the permissions the user has now: the page's scope is as old as the open page. `nil` marks an
  invitation that no longer exists; a user who may not read invitations gets none.
  """
  @spec invites([map()], Scope.t()) :: %{String.t() => map() | nil}
  def invites(turns, scope) do
    calls =
      for %{role: :assistant, tools: tools} <- turns,
          %{name: @invite_tool, status: :done, record_id: id} = tool when is_binary(id) <- tools,
          do: {tool.id, id}

    with [_call | _rest] <- calls,
         {:ok, scope} <-
           ToolPolicy.fresh_scope(%{user_id: scope.actor.id, organization_id: scope.tenant}) do
      for {call_id, id} <- calls,
          {:ok, invite} <- [Core.get_invite(id, scope: scope, not_found_error?: false)],
          into: %{},
          do: {call_id, invite}
    else
      _none -> %{}
    end
  end

  @doc """
  Derives the ID the confirmed invoice is issued with from the conversation and the tool call, so
  the card finds the issued document again after a reload instead of offering to issue it twice.
  A UUIDv7 with the conversation's timestamp and the rest taken from a hash.
  """
  @spec confirmation_id(String.t(), String.t()) :: String.t()
  def confirmation_id(conversation_id, call_id) do
    <<timestamp::48, _rest::80>> = Ecto.UUID.dump!(conversation_id)
    <<rand_a::12, rand_b::62, _::182>> = :crypto.hash(:sha256, conversation_id <> call_id)
    Ecto.UUID.load!(<<timestamp::48, 7::4, rand_a::12, 2::2, rand_b::62>>)
  end

  # The model names each script for the user.
  defp script_title(%{name: "run_script", arguments: %{"title" => title}}) when is_binary(title), do: title

  defp script_title(_call), do: nil

  # One sentence about what was looked at, in the user's terms, and one line per step. Calls
  # waiting for approval are on the approval card, not steps, and what the assistant reads up on
  # before it looks tells the user nothing.
  defp steps(tools) do
    tools
    |> Enum.reject(&(&1.status == :pending or &1.name in ["read_skill", "describe_operations"]))
    |> taken_steps()
  end

  defp taken_steps([]), do: nil

  defp taken_steps(tools) do
    items =
      tools
      |> Enum.filter(&(&1.status == :done and &1.count != nil))
      |> Enum.group_by(& &1.name, & &1.count)
      |> Enum.flat_map(fn {name, counts} -> List.wrap(reviewed(name, Enum.sum(counts))) end)

    # The model corrects a script or a chart that failed and runs it again, so only the last one
    # of each counts.
    last = Map.new(tools, &{&1.name, &1.id})

    failed =
      Enum.count(
        tools,
        &(&1.status in [:error, :unknown] and
            (&1.name not in ["run_script", Chart.name()] or &1.id == last[&1.name]))
      )

    %{
      summary:
        if(items == [],
          do: ngettext("Took %{count} step", "Took %{count} steps", length(tools)),
          else: gettext("Reviewed %{items}", items: join_items(items))
        ),
      failure: if(failed > 0, do: ngettext("%{count} step failed", "%{count} steps failed", failed)),
      lines:
        Enum.map(
          tools,
          &%{id: &1.id, label: &1.label, result: tool_status_label(&1.status, &1.summary)}
        )
    }
  end

  defp join_items([item]), do: item

  defp join_items(items) do
    {init, [last]} = Enum.split(items, -1)
    gettext("%{items} and %{last}", items: Enum.join(init, ", "), last: last)
  end

  defp reviewed("list_transactions", n), do: ngettext("%{count} bank transaction", "%{count} bank transactions", n)

  defp reviewed("list_sales_invoices", n), do: ngettext("%{count} sales invoice", "%{count} sales invoices", n)

  defp reviewed("list_cost_invoices", n), do: ngettext("%{count} cost invoice", "%{count} cost invoices", n)

  defp reviewed("list_pro_formas", n), do: ngettext("%{count} pro forma", "%{count} pro formas", n)

  defp reviewed("list_expected_invoices", n), do: ngettext("%{count} invoice forecast", "%{count} invoice forecasts", n)

  defp reviewed("suggest_transaction_invoices", n),
    do: ngettext("%{count} candidate invoice", "%{count} candidate invoices", n)

  defp reviewed(name, n) when name in ["suggest_sales_invoice_transactions", "suggest_cost_invoice_transactions"],
    do: ngettext("%{count} candidate payment", "%{count} candidate payments", n)

  defp reviewed("list_monthly_salaries", n), do: ngettext("%{count} monthly salary", "%{count} monthly salaries", n)

  defp reviewed("suggest_transaction_salaries", n),
    do: ngettext("%{count} candidate salary", "%{count} candidate salaries", n)

  defp reviewed("list_counterparties", n), do: ngettext("%{count} counterparty", "%{count} counterparties", n)

  defp reviewed("list_sessions", n), do: ngettext("%{count} work session", "%{count} work sessions", n)

  defp reviewed("list_leave_requests", n), do: ngettext("%{count} leave request", "%{count} leave requests", n)

  defp reviewed("list_projects", n), do: ngettext("%{count} project", "%{count} projects", n)

  defp reviewed("list_analysis_entries", n), do: ngettext("%{count} analysis entry", "%{count} analysis entries", n)

  defp reviewed("list_analysis_tags", n), do: ngettext("%{count} analysis tag", "%{count} analysis tags", n)

  defp reviewed(_name, _n), do: nil

  defp tool_status_label(:done, nil), do: gettext("Completed")
  defp tool_status_label(:done, summary), do: summary
  defp tool_status_label(:pending, _summary), do: gettext("Waiting")
  defp tool_status_label(:denied, _summary), do: gettext("Not performed")
  defp tool_status_label(:unknown, _summary), do: gettext("Check the result")
  defp tool_status_label(:error, _summary), do: gettext("Error")

  @doc "Loads the selected conversation subject with the current user's permissions."
  @spec subject(map(), Scope.t()) :: map() | nil
  def subject(%{subject: %{"type" => "analysis"} = subject}, _scope) do
    %{type: "analysis", view: subject["view"], analysis: subject}
  end

  def subject(%{subject: subject}, scope) when not is_nil(subject) do
    %{type: subject["type"], record: subject_record(subject, scope)}
  end

  def subject(_conversation, _scope), do: nil

  defp subject_record(%{"type" => type, "id" => id}, scope) do
    kind =
      case type do
        "employee" -> :employee
        "project" -> :project
        "transaction" -> :transaction
        "sales_invoice" -> :sales
        "cost_invoice" -> :cost
      end

    case read_records(kind, [id], scope) do
      [record] -> record(kind, record)
      [] -> nil
    end
  end

  # A list longer than this shows its first @visible_records rows and expands in place.
  @collapsed_after 10
  @visible_records 8

  # Markdown tables with a record per row (see the prompt) become dense record rows and a task
  # list of candidates becomes a pick list; the rest of the answer stays sanitized HTML. Wider
  # tables are comparisons and keep their columns.
  defp blocks(text, id) do
    text
    |> keep_numbers_whole()
    |> MDEx.parse_document!(extension: [table: true, strikethrough: true, tasklist: true])
    |> Map.fetch!(:nodes)
    |> Enum.chunk_by(&block_kind/1)
    |> Enum.with_index()
    |> Enum.flat_map(fn {nodes, index} ->
      case block_kind(hd(nodes)) do
        :html ->
          [{:html, html(nodes)}]

        kind ->
          nodes
          |> Enum.with_index()
          |> Enum.map(fn {node, nth} ->
            structured(kind, node, "#{id}-#{kind}-#{index}-#{nth}")
          end)
      end
    end)
  end

  # Polish groups thousands with a space, where a narrow table cell would break the number.
  defp keep_numbers_whole(text), do: String.replace(text, ~r/(?<=\d) (?=\d{3}(?!\d))/, "\u00A0")

  defp block_kind(%MDEx.Table{nodes: [%{nodes: cells} | _]}) do
    if length(cells) <= 4, do: :records, else: :html
  end

  defp block_kind(%MDEx.List{is_task_list: true, nodes: items}) do
    if Enum.all?(items, &(length(candidate_cells(&1)) == 5)), do: :pick, else: :html
  end

  defp block_kind(_node), do: :html

  defp structured(:records, table, id), do: {:records, records(table, id)}

  defp structured(:pick, list, id), do: {:pick, %{id: id, candidates: Enum.map(list.nodes, &candidate/1)}}

  # A candidate is "date | counterparty | title | evidence | amount"; caveats in the evidence are
  # emphasized (see the prompt).
  defp candidate(item) do
    [date, who, title, evidence, amount] = Enum.map(candidate_cells(item), &trim_cell/1)

    %{
      date: html(date),
      counterparty: html(who),
      title: html(title),
      evidence: html(evidence),
      amount: html(amount),
      amount_tone: amount_tone(plain_text(%{nodes: amount}), links(item.nodes)),
      choice: Enum.map_join([date, who, amount], " · ", &plain_text(%{nodes: &1}))
    }
  end

  defp candidate_cells(%MDEx.TaskItem{nodes: [%MDEx.Paragraph{nodes: nodes}]}) do
    nodes
    |> Enum.flat_map(fn
      %MDEx.Text{literal: literal} = text ->
        literal
        |> String.split("|")
        |> Enum.map_intersperse(:cell, &%{text | literal: &1})

      node ->
        [node]
    end)
    |> Enum.chunk_by(&(&1 == :cell))
    |> Enum.reject(&(&1 == [:cell]))
  end

  defp candidate_cells(_item), do: []

  # Trims the spaces around the separators, keeping those between the cell's own nodes.
  defp trim_cell(nodes) do
    nodes
    |> List.update_at(0, &trim_text(&1, :leading))
    |> List.update_at(-1, &trim_text(&1, :trailing))
    |> Enum.reject(&match?(%MDEx.Text{literal: ""}, &1))
  end

  defp trim_text(%MDEx.Text{literal: literal} = text, :leading), do: %{text | literal: String.trim_leading(literal)}

  defp trim_text(%MDEx.Text{literal: literal} = text, :trailing), do: %{text | literal: String.trim_trailing(literal)}

  defp trim_text(node, _side), do: node

  defp records(table, id) do
    rows =
      for %MDEx.TableRow{header: false, nodes: cells} <- table.nodes do
        [title | rest] = cells
        {meta, amount} = if rest == [], do: {[], nil}, else: Enum.split(rest, -1)
        amount = amount && hd(amount)

        %{
          title: html(title.nodes),
          meta: meta |> Enum.reject(&(plain_text(&1) == "")) |> Enum.map(&html(&1.nodes)),
          amount: amount && html(amount.nodes),
          amount_tone: amount && amount_tone(plain_text(amount), links(cells))
        }
      end

    %{
      id: id,
      rows: rows,
      collapse?: length(rows) > @collapsed_after,
      visible: @visible_records
    }
  end

  # Costs are written with a minus (see the prompt); a link to a cost invoice also marks one.
  defp amount_tone(amount, links) do
    cond do
      not Regex.match?(~r/\d/u, amount) or
          not Regex.match?(~r/zł|PLN|EUR|USD|GBP|CHF|€|\$|£/u, amount) ->
        nil

      String.starts_with?(amount, ["-", "−", "–"]) ->
        :expense

      Enum.any?(links, &String.contains?(&1, "/kosztowe/")) ->
        :expense

      true ->
        :income
    end
  end

  defp plain_text(%{literal: literal}) when is_binary(literal), do: literal
  defp plain_text(%{nodes: nodes}), do: nodes |> Enum.map_join(&plain_text/1) |> String.trim()
  defp plain_text(_node), do: ""

  defp links(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &links/1)
  defp links(%MDEx.Link{url: url} = link), do: [url | links(link.nodes)]
  defp links(%{nodes: nodes}), do: links(nodes)
  defp links(_node), do: []

  # sobelow_skip ["XSS.Raw"]
  # Model text is untrusted: MDEx omits raw HTML and Ammonia sanitizes the generated HTML.
  defp html(nodes) do
    %MDEx.Document{nodes: nodes}
    |> MDEx.to_html!(
      extension: [table: true, strikethrough: true],
      render: [unsafe: false],
      sanitize: MDEx.Document.default_sanitize_options()
    )
    |> Phoenix.HTML.raw()
  end

  # Writes that delete or forget something, so their plan is confirmed with the destructive button.
  # Archiving, unlinking, withdrawing a confirmed category and the like can be undone and are not listed.
  @deletes ~w(delete_cost_invoice delete_sales_invoice_draft delete_expected_transaction
              delete_expected_invoice delete_organization_invite delete_counterparty_third_party)
  @forgets ~w(forget_notes)
  @withdraws ~w(forget_counterparty_categories)
  @removals @deletes ++ @forgets
  # Red for what they take away for good (pending invitations, a client link), but they delete no record
  # the person asked about, so the label and the note stay those of any change.
  @irreversible ~w(archive_member revoke_sales_invoice_client_link)

  @doc "Builds the decision preview from tool arguments and records read with the user's scope."
  @spec plan(map(), Scope.t()) :: map()
  def plan(conversation, scope) do
    {:ok, %{tool_calls: calls}} =
      Tools.extract(%{tool_calls: Assistant.pending_calls(conversation)})

    calls =
      calls
      |> Changes.with_earlier_emails()
      |> PaymentSteps.follow(scope)
      |> Enum.map(&(&1 |> call_changes(scope) |> refuse_step()))

    references =
      calls
      |> Enum.flat_map(fn
        {_call, {:ok, references}, _changes} -> references
        {_call, {:refused, references, _reason}, _changes} -> references
        {_call, _unavailable, _changes} -> []
      end)
      |> Enum.uniq()

    records = load_records(references, scope)

    previews =
      Enum.map(calls, fn {call, references, changes} ->
        %{
          id: call.id,
          label: tool_label(call.name),
          records: preview_records(references, records),
          changes: changes,
          warning: if(match?({:ok, _references}, references), do: Changes.warning(call, scope)),
          mismatch: if(match?({:ok, _references}, references), do: Changes.mismatch(call, scope)),
          refusal_title: refusal_title(references),
          refusal: refusal(references)
        }
      end)

    readable? = Enum.all?(previews, &Enum.all?(&1.records))

    names = Enum.map(calls, fn {call, _references, _changes} -> call.name end)

    %{
      available?: readable? and not Enum.any?(previews, & &1.refusal),
      readable?: readable?,
      lists_changes?: Enum.any?(calls, fn {call, _references, _changes} -> Changes.lists_changes?(call.name) end),
      destructive?: Enum.any?(names, &(&1 in @removals or &1 in @irreversible)),
      only_removals?: only?(names, @removals),
      action: approval_action(names),
      calls: previews
    }
  end

  defp approval_action(names) do
    cond do
      only?(names, @deletes) -> :delete
      only?(names, @forgets) -> :forget
      only?(names, @withdraws) -> :withdraw
      true -> :confirm
    end
  end

  defp only?(names, listed), do: names != [] and Enum.all?(names, &(&1 in listed))

  # Writes that change fields show them before and after; those not covered show only their records.
  defp call_changes(call, scope) do
    if Changes.covers?(call.name) do
      case Changes.preview(call, scope) do
        {:ok, references, changes} -> {call, {:ok, references}, changes}
        {:refused, references, reason, changes} -> {call, {:refused, references, reason}, changes}
        failure -> {call, failure, []}
      end
    else
      {call, references(call), []}
    end
  end

  # An earlier call of the card may leave a record so that this one would fail.
  defp refuse_step({%{step: {:error, reason}} = call, {:ok, references}, changes}),
    do: {call, {:refused, references, Gettext.gettext(Firmowid.Gettext, reason)}, changes}

  defp refuse_step(call), do: call

  defp preview_records({:ok, references}, records), do: Enum.map(references, &Map.get(records, &1))

  defp preview_records({:refused, references, _reason}, records), do: preview_records({:ok, references}, records)

  defp preview_records(:error, _records), do: [nil]
  defp preview_records(:unchanged, _records), do: []

  # Only some refusals have a heading of their own.
  defp refusal_title({:refused, _references, {title, _text}}), do: title
  defp refusal_title(_call), do: nil

  defp refusal(:unchanged), do: gettext("This changes nothing. Reject this proposal.")
  defp refusal({:refused, _references, {_title, text}}), do: text
  defp refusal({:refused, _references, reason}), do: reason
  defp refusal(_approvable), do: nil

  defp references(%{
         name: "disconnect_sales_invoice_transactions",
         arguments: %{"id" => id, "input" => %{"transaction_ids" => ids}}
       })
       when is_list(ids) do
    {:ok, [{:sales, id} | Enum.map(ids, &{:transaction, &1})]}
  end

  defp references(%{
         name: "disconnect_cost_invoice_transactions",
         arguments: %{"id" => id, "input" => %{"transaction_ids" => ids}}
       })
       when is_list(ids) do
    {:ok, [{:cost, id} | Enum.map(ids, &{:transaction, &1})]}
  end

  defp references(%{name: name, arguments: %{"id" => id, "input" => %{"transaction_ids" => ids}}})
       when name in @expected_tools and is_list(ids) do
    {:ok, [{:expected, id} | Enum.map(ids, &{:transaction, &1})]}
  end

  defp references(%{name: "restore_transaction_for_matching", arguments: %{"id" => id}}), do: {:ok, [{:transaction, id}]}

  defp references(%{
         name: "link_sales_invoice_counterparty",
         arguments: %{"id" => id, "input" => %{"counterparty_id" => counterparty_id}}
       }), do: {:ok, [{:sales, id}, {:counterparty, counterparty_id}]}

  # ToolLoop requests approval before validating the tool name and arguments.
  # A malformed call must remain rejectable, but cannot produce an approvable preview.
  defp references(_call), do: :error

  defp load_records(references, scope) do
    references
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn {kind, ids} ->
      kind |> read_records(ids, scope) |> Enum.map(&{{kind, &1.id}, record(kind, &1)})
    end)
    |> Map.new()
  end

  defp read_records(:counterparty, ids, scope) do
    query = Ash.Query.filter(Firmowid.Invoicing.Counterparty, id in ^ids)

    found(
      Invoicing.list_counterparties(%{status: :all},
        scope: scope,
        query: query,
        load: [:display_label]
      )
    )
  end

  defp read_records(:third_party, ids, scope) do
    query = Ash.Query.filter(Firmowid.Invoicing.CounterpartyThirdParty, id in ^ids)

    found(
      Invoicing.list_counterparty_third_parties(%{},
        scope: scope,
        query: query,
        load: [buyer: :display_label, party: :display_label]
      )
    )
  end

  defp read_records(:expected, ids, scope) do
    query = Ash.Query.filter(Firmowid.Finances.ExpectedTransaction, id in ^ids)
    found(Finances.list_expected_transactions(%{}, scope: scope, query: query))
  end

  defp read_records(:expected_invoice, ids, scope) do
    query = Ash.Query.filter(Firmowid.Invoicing.ExpectedInvoice, id in ^ids)

    found(
      Invoicing.list_expected_invoices(%{},
        scope: scope,
        query: query,
        load: [:buyer_display_name_label]
      )
    )
  end

  defp read_records(:employee, ids, scope) do
    Enum.flat_map(ids, fn id ->
      case Core.get_member(id, scope: scope, load: [:display_name]) do
        {:ok, member} -> [member]
        {:error, %Forbidden{}} -> []
        {:error, _not_found} -> member_from_account(id, scope)
      end
    end)
  end

  defp read_records(:project, ids, scope) do
    Enum.flat_map(ids, &(&1 |> Project.get(scope: scope) |> found()))
  end

  defp read_records(:session, ids, scope) do
    Enum.flat_map(
      ids,
      &(&1 |> Session.current_session(scope: scope, load: [:project]) |> found())
    )
  end

  defp read_records(kind, ids, scope) do
    {read, loads} =
      case kind do
        :sales ->
          {&Invoicing.list_sales_invoices/2, [:effective_amount, :effective_buyer_display_name_label]}

        :cost ->
          {&Invoicing.list_cost_invoices/2, [:effective_amount, :effective_seller_display_name]}

        :transaction ->
          {&Finances.list_transactions/2, [:counterparty_display_name, :direction]}
      end

    found(read.(%{ids: ids}, scope: scope, page: false, load: loads))
  end

  # Conversations saved before employees were addressed by membership stored the
  # account id, so fall back to the account's membership in this organization.
  defp member_from_account(id, scope) do
    case Core.get_org_user(%{id: id}, scope: scope, load: [member: :display_name]) do
      {:ok, %{member: %{} = member}} -> [member]
      _missing -> []
    end
  end

  # A record the user cannot read, or no longer exists, is left out; other failures are bugs.
  defp found({:ok, records}) when is_list(records), do: records
  defp found({:ok, record}), do: [record]
  defp found({:error, %Forbidden{}}), do: []
  defp found({:error, %Invalid{}}), do: []
  defp found({:error, error}), do: raise(Ash.Error.to_error_class(error))

  defp record(:session, session) do
    minutes =
      session.end_datetime && DateTime.diff(session.end_datetime, session.start_datetime, :minute)

    %{
      label: (session.project && session.project.name) || gettext("Work session"),
      description: session.title,
      amount:
        minutes &&
          "#{div(minutes, 60)}:#{String.pad_leading(to_string(rem(minutes, 60)), 2, "0")}",
      amount_tone: nil,
      date: LocalDate.of(session.start_datetime),
      path: nil,
      kind: gettext("Work session")
    }
  end

  defp record(:sales, invoice) do
    %{
      label: invoice.invoice_number || gettext("Draft invoice"),
      description: invoice.effective_buyer_display_name_label,
      amount: invoice.effective_amount,
      amount_tone: :income,
      date: invoice.issue_date,
      path: Navigation.sales_invoice_show_path(invoice),
      kind: gettext("Sales invoice")
    }
  end

  defp record(:cost, invoice) do
    %{
      label: invoice.invoice_identifier || gettext("Cost invoice"),
      description: invoice.effective_seller_display_name,
      amount: invoice.effective_amount,
      amount_tone: :expense,
      date: invoice.issue_date,
      path: Navigation.cost_invoice_show_path(invoice),
      kind: gettext("Cost invoice")
    }
  end

  defp record(:counterparty, counterparty) do
    %{
      label: counterparty.display_label,
      description:
        Enum.join(
          Enum.reject([counterparty.full_name, counterparty.tax_id], &(&1 in [nil, ""])),
          " · "
        ),
      amount: nil,
      amount_tone: nil,
      date: nil,
      path: ManagementNavigation.counterparty_path(counterparty.id),
      kind: gettext("Counterparty")
    }
  end

  defp record(:third_party, relation) do
    %{
      label: relation.party.display_label,
      description: gettext("Buyer: %{buyer}", buyer: relation.buyer.display_label),
      amount: nil,
      amount_tone: nil,
      date: nil,
      path: ManagementNavigation.counterparty_path(relation.buyer_id),
      kind: ThirdPartyRoles.party_label(relation)
    }
  end

  defp record(:transaction, transaction) do
    %{
      label: transaction.counterparty_display_name || gettext("Bank transaction"),
      description: transaction.remittance_information_unstructured,
      amount: transaction.amount,
      amount_tone: transaction.direction,
      date: transaction.booking_date,
      path: Navigation.transaction_show_path(transaction),
      kind: gettext("Bank transaction")
    }
  end

  defp record(:expected, expected) do
    %{
      label: expected.counterparty_name || gettext("Expected transaction"),
      description: expected.description,
      amount: expected.amount,
      amount_tone: if(Money.positive?(expected.amount), do: :income, else: :expense),
      date: expected.date,
      path: Navigation.transactions_list_path(),
      kind: gettext("Expected transaction")
    }
  end

  defp record(:expected_invoice, expected) do
    %{
      label: expected.buyer_display_name_label,
      description: Enum.map_join(expected.items, ", ", & &1.name),
      amount: expected.amount,
      amount_tone: :income,
      date: expected.issue_date,
      path: Navigation.expected_invoice_show_path(expected),
      kind: gettext("Invoice forecast")
    }
  end

  defp record(:employee, member) do
    %{
      label: member.display_name,
      description: nil,
      amount: nil,
      amount_tone: nil,
      date: nil,
      path: ManagementNavigation.employee_path(member.id),
      kind: gettext("Employee")
    }
  end

  defp record(:project, project) do
    %{
      label: project.name,
      description: nil,
      amount: nil,
      amount_tone: nil,
      date: nil,
      path: ManagementNavigation.project_path(project.id),
      kind: gettext("Project")
    }
  end

  defp decode_content(content) when is_binary(content) do
    case Jason.decode(content) do
      {:ok, decoded} -> decoded
      {:error, _} -> content
    end
  end

  defp decode_content(content), do: content
  defp result_status(nil, _payload), do: :pending
  defp result_status(_result, %{"errors" => [_ | _]}), do: :error

  defp result_status(_result, %{"error" => error}) when is_binary(error) do
    cond do
      String.contains?(error, "Outcome unknown") -> :unknown
      String.contains?(String.downcase(error), ["denied", "not run"]) -> :denied
      true -> :error
    end
  end

  defp result_status(_result, %{"error" => _}), do: :error
  defp result_status(%{is_error: true}, _payload), do: :error
  defp result_status(_result, _payload), do: :done

  defp result_summary(%{"results" => results}) when is_list(results) do
    ngettext("%{count} result", "%{count} results", length(results))
  end

  defp result_summary(_payload), do: nil

  defp result_count(%{"results" => results}) when is_list(results), do: length(results)
  defp result_count(_payload), do: nil

  defp tool_label("run_script"), do: gettext("Check company data")
  defp tool_label("list_transactions"), do: gettext("Search transactions")
  defp tool_label("list_sales_invoices"), do: gettext("Search sales invoices")
  defp tool_label("list_cost_invoices"), do: gettext("Search cost invoices")
  defp tool_label("list_payables"), do: gettext("Check what to pay")
  defp tool_label("suggest_transaction_invoices"), do: gettext("Find matching invoices")
  defp tool_label("list_missing_invoices"), do: gettext("Check missing invoices")
  defp tool_label("suggest_sales_invoice_transactions"), do: gettext("Find invoice payments")
  defp tool_label("suggest_cost_invoice_transactions"), do: gettext("Find invoice payments")

  defp tool_label("calculate_late_payment_interest"), do: gettext("Calculate interest for late payment")

  defp tool_label("list_payment_proposals"), do: gettext("Check payments that match invoices")
  defp tool_label("connect_sales_invoice_transactions"), do: gettext("Link invoice payments")
  defp tool_label("connect_cost_invoice_transactions"), do: gettext("Link invoice payments")

  defp tool_label("disconnect_sales_invoice_transactions"), do: gettext("Unlink invoice payments")

  defp tool_label("disconnect_cost_invoice_transactions"), do: gettext("Unlink invoice payments")

  defp tool_label("skip_transaction_for_matching"), do: gettext("Skip the transaction in matching")

  defp tool_label("restore_transaction_for_matching"), do: gettext("Restore a skipped transaction")

  defp tool_label("sync_bank_accounts"), do: gettext("Synchronize bank accounts")
  defp tool_label("get_bank_sync_status"), do: gettext("Check the bank synchronization")

  defp tool_label("skip_cost_invoice"), do: gettext("Skip the cost invoice in matching")
  defp tool_label("restore_cost_invoice"), do: gettext("Restore the skipped cost invoice")
  defp tool_label("delete_cost_invoice"), do: gettext("Delete the cost invoice")
  defp tool_label("get_company_brief"), do: gettext("Check what is new and waiting")
  defp tool_label("list_inbox_overdue_costs"), do: gettext("Check overdue costs in the inbox")
  defp tool_label("skip_overdue_costs"), do: gettext("Skip overdue costs")
  defp tool_label("restore_skipped_costs"), do: gettext("Restore the skipped costs")
  defp tool_label("skip_sales_invoice"), do: gettext("Skip the sales invoice in matching")
  defp tool_label("restore_sales_invoice"), do: gettext("Restore the skipped sales invoice")
  defp tool_label("delete_sales_invoice_draft"), do: gettext("Delete the invoice draft")

  defp tool_label("copy_sales_invoice_to_draft"), do: gettext("Save a copy of the invoice as a draft")

  defp tool_label("create_sales_invoice_client_link"), do: gettext("Get the client link")

  defp tool_label("create_sales_invoice_payment_reminder"), do: gettext("Write a payment reminder")

  defp tool_label("send_sales_invoice_email"), do: gettext("E-mail the invoice to the buyer")

  defp tool_label("send_sales_invoice_payment_reminder"), do: gettext("E-mail a payment reminder to the buyer")

  defp tool_label("revoke_sales_invoice_client_link"), do: gettext("Turn off the client link")
  defp tool_label("create_expected_transaction"), do: gettext("Add an expected transaction")
  defp tool_label("update_expected_transaction"), do: gettext("Change the expected transaction")

  defp tool_label("restore_expected_transaction"), do: gettext("Undo the edit of the expected transaction")

  defp tool_label("delete_expected_transaction"), do: gettext("Delete the expected transaction")

  defp tool_label("look_up_company"), do: gettext("Check the company in the registers")
  defp tool_label("create_counterparty"), do: gettext("Add a counterparty")
  defp tool_label("edit_counterparty"), do: gettext("Change the counterparty's details")
  defp tool_label("archive_counterparty"), do: gettext("Archive the counterparty")

  defp tool_label("unarchive_counterparty"), do: gettext("Restore the counterparty from the archive")

  defp tool_label("create_counterparty_third_party"), do: gettext("Add a third party to the buyer's invoices")

  defp tool_label("edit_counterparty_third_party"), do: gettext("Change the third party on the buyer's invoices")

  defp tool_label("delete_counterparty_third_party"), do: gettext("Remove the third party from the buyer's invoices")

  defp tool_label("create_project"), do: gettext("Add a project")
  defp tool_label("edit_project"), do: gettext("Change the project's details")
  defp tool_label("add_project_members"), do: gettext("Assign people to the project")
  defp tool_label("remove_project_members"), do: gettext("Remove people from the project")
  defp tool_label("archive_project"), do: gettext("Archive the project")
  defp tool_label("unarchive_project"), do: gettext("Restore the project from the archive")

  defp tool_label("confirm_counterparty_categories"),
    do: gettext("Set the category of all the counterparty's entries, also future ones")

  defp tool_label("forget_counterparty_categories"), do: gettext("Withdraw the counterparty's confirmed category")

  defp tool_label("create_analysis_tag"), do: gettext("Add an analysis category")
  defp tool_label("rename_analysis_tag"), do: gettext("Rename the analysis category")

  defp tool_label("set_analysis_tag_overhead"), do: gettext("Change the type of the analysis category")

  defp tool_label("list_expected_transactions"), do: gettext("Search expected transactions")

  defp tool_label("connect_expected_transaction_transactions"), do: gettext("Link payments to an expected transaction")

  defp tool_label("disconnect_expected_transaction_transactions"),
    do: gettext("Unlink payments from an expected transaction")

  defp tool_label("get_ksef_connection_status"), do: gettext("Check the KSeF connection")
  defp tool_label("get_ksef_outage_status"), do: gettext("Check for a KSeF outage")
  defp tool_label("prepare_transfers"), do: gettext("Prepare transfer titles")
  defp tool_label("get_next_sales_invoice_number"), do: gettext("Find the next invoice number")
  defp tool_label("wait_for_ksef_submissions"), do: gettext("Wait for KSeF")

  defp tool_label("add_cost_invoice_from_attachment"), do: gettext("Add a cost invoice from the file")

  defp tool_label("wait_for_cost_invoice_files"), do: gettext("Read the invoice file")

  defp tool_label("list_unread_cost_invoice_files"), do: gettext("Check the files that could not be read")

  defp tool_label("read_cost_invoice_file_again"), do: gettext("Read the invoice file again")
  defp tool_label("list_monthly_salaries"), do: gettext("Search monthly salaries")
  defp tool_label("suggest_transaction_salaries"), do: gettext("Find a matching salary")
  defp tool_label("suggest_transaction_delegations"), do: gettext("Find a matching business trip")
  defp tool_label("list_counterparties"), do: gettext("Search counterparties")

  defp tool_label("link_sales_invoice_counterparty"), do: gettext("Link the invoice to a counterparty")

  defp tool_label("list_sessions"), do: gettext("Search work sessions")
  defp tool_label("get_current_session"), do: gettext("Check the running work session")
  defp tool_label("list_leave_requests"), do: gettext("Search leave requests")
  defp tool_label("get_shared_birthday"), do: gettext("Check your shared birthday")
  defp tool_label("get_team_presence"), do: gettext("Check who works today")
  defp tool_label("list_projects"), do: gettext("Search projects")
  defp tool_label("get_sales_invoice"), do: gettext("Open a sales invoice")
  defp tool_label("get_cost_invoice"), do: gettext("Open a cost invoice")
  defp tool_label("show_invoice"), do: gettext("Show an invoice")
  defp tool_label("show_chart"), do: gettext("Draw a chart")
  defp tool_label("preview_sales_invoice"), do: gettext("Check invoice details")
  defp tool_label("preview_sales_invoice_correction"), do: gettext("Check correction details")
  defp tool_label("list_pro_formas"), do: gettext("Search pro formas")
  defp tool_label("get_pro_forma"), do: gettext("Open the pro forma")
  defp tool_label("preview_pro_forma"), do: gettext("Check pro forma details")

  defp tool_label("create_invoice_draft_from_pro_forma"), do: gettext("Save an invoice draft from the pro forma")

  defp tool_label("list_expected_invoices"), do: gettext("Search invoice forecasts")
  defp tool_label("create_expected_invoice"), do: gettext("Add an invoice forecast")
  defp tool_label("update_expected_invoice"), do: gettext("Change the invoice forecast")
  defp tool_label("skip_expected_invoice"), do: gettext("Skip the invoice forecast")
  defp tool_label("delete_expected_invoice"), do: gettext("Delete the invoice forecast")

  defp tool_label("create_invoice_draft_from_expected_invoice"), do: gettext("Save an invoice draft from the forecast")

  defp tool_label("list_analysis_entries"), do: gettext("Search analysis entries")
  defp tool_label("list_analysis_tags"), do: gettext("Search analysis tags")

  defp tool_label("update_sales_invoice_internal_note"), do: gettext("Change the sales invoice note")

  defp tool_label("update_cost_invoice_internal_note"), do: gettext("Change the cost invoice note")

  defp tool_label("update_transaction_internal_note"), do: gettext("Change the transaction note")

  defp tool_label("refuse_payment_match"), do: gettext("Mark that the transfer does not pay the invoice")

  defp tool_label("restore_payment_match"), do: gettext("Allow the invoice and the transfer to be proposed again")

  defp tool_label("connect_transaction_salary"), do: gettext("Assign the transfer to a salary")

  defp tool_label("disconnect_transaction_salary"), do: gettext("Unassign the transfer from a salary")

  defp tool_label("connect_transaction_delegation"), do: gettext("Assign the transfer to a business trip")

  defp tool_label("disconnect_transaction_delegation"), do: gettext("Unassign the transfer from a business trip")

  defp tool_label("set_analysis_entry_category"), do: gettext("Set the analysis category")

  defp tool_label("set_analysis_entry_project_tags"), do: gettext("Assign projects in the analysis")

  defp tool_label("start_session"), do: gettext("Start a work session")
  defp tool_label("stop_current_session"), do: gettext("Stop the work session")
  defp tool_label("edit_session"), do: gettext("Edit a work session")
  defp tool_label("add_sessions"), do: gettext("Add work sessions")
  defp tool_label("mark_workplace"), do: gettext("Mark where you work")
  defp tool_label("create_leave_request"), do: gettext("Request leave")
  defp tool_label("update_profile"), do: gettext("Update your profile")
  defp tool_label("create_sales_invoice_draft"), do: gettext("Save an invoice draft")
  defp tool_label("search_notes"), do: gettext("Search notes from earlier conversations")
  defp tool_label("open_note"), do: gettext("Read an earlier conversation")
  defp tool_label("forget_notes"), do: gettext("Forget")
  defp tool_label("update_sales_invoice_draft"), do: gettext("Update the invoice draft")
  defp tool_label("create_organization_invite"), do: gettext("Invite a person to the company")
  defp tool_label("delete_organization_invite"), do: gettext("Delete the invitation")
  defp tool_label("change_member_role"), do: gettext("Change the person's role")
  defp tool_label("archive_member"), do: gettext("Archive the person")
  defp tool_label("restore_member"), do: gettext("Restore the person")
  defp tool_label("accept_leave_request"), do: gettext("Approve the leave request")
  defp tool_label("decline_leave_request"), do: gettext("Reject the leave request")
  defp tool_label("request_stripe_invoice"), do: gettext("Issue the invoice of a Stripe payment")
  defp tool_label("list_tax_payments"), do: gettext("Check taxes and ZUS to pay")
  defp tool_label("create_tax_year"), do: gettext("Save the tax settings of the year")
  defp tool_label("update_tax_year"), do: gettext("Change the tax settings of the year")
  defp tool_label(_name), do: gettext("Unknown operation")
end
