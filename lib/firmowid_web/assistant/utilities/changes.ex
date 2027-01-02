defmodule FirmowidWeb.Assistant.Utilities.Changes do
  @moduledoc """
  What a proposed write changes, for its approval card: the records it touches and each field
  before and after, read with the user's permissions. Covers the writes whose effect the record
  rows alone do not show.

  A malformed call or a record the user cannot read gives `:error`, a write that changes nothing
  gives `:unchanged` or `:refused` with how things stand, and one its action rejects gives `:refused`
  with the action's reason and, when they tell what was asked for, the changes: each time the card stays rejectable but not approvable.
  """
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Changes.InvalidChanges
  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Ash.Resource.Info
  alias Firmowid.Analysis.CategoryReview
  alias Firmowid.Analysis.CategoryTotals
  alias Firmowid.Analysis.CounterpartyCategory
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Analysis.IndustryTemplate
  alias Firmowid.Analysis.Services.CounterpartyCategories
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Assistant
  alias Firmowid.Blobs
  alias Firmowid.Core
  alias Firmowid.Core.UserRole
  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Delegations
  alias Firmowid.Delegations.Settlement
  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.BankSync
  alias Firmowid.Finances.Changes.ConnectDelegation
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Actions.ClientLink
  alias Firmowid.Invoicing.Actions.PaymentMatchRefusal
  alias Firmowid.Invoicing.Actions.PaymentReminder
  alias Firmowid.Invoicing.Actions.SendInvoiceEmail
  alias Firmowid.Invoicing.Actions.SendPaymentReminder
  alias Firmowid.Invoicing.Changes.AssignTransferAmounts
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias Firmowid.Invoicing.CountryCodes
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ExpectedInvoice.Document
  alias Firmowid.Invoicing.InboxCosts
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoice.Preview
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.Invoicing.Services.ExpectedToInvoice
  alias Firmowid.Invoicing.Services.ProFormaToInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Invoicing.Services.SalesInvoiceCopy
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Ksef.VatRate
  alias Firmowid.Scope
  alias Firmowid.Taxes
  alias Firmowid.Taxes.Partner
  alias Firmowid.Taxes.TaxYear.Changes.FitLegalForm
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.DayWorkplace
  alias Firmowid.Timetracker.LeaveRequest
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Analysis.Components.PeriodDetails
  alias FirmowidWeb.Analysis.Utilities.Amounts
  alias FirmowidWeb.Delegations.Utilities.DelegationPresentation
  alias FirmowidWeb.Invoicing.Utilities.ThirdPartyRoles
  alias FirmowidWeb.Invoicing.Utilities.VatExemption
  alias FirmowidWeb.Settings.Utilities.TaxSettings
  alias FirmowidWeb.Timetracker.Utilities.LeavePresentation

  require Ash.Query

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
  @tax_year_settings [:vat_period, :cit_rate, :cit_advances, :accident_insurance_rate]
  @partner_settings [
    :profit_share,
    :income_tax,
    :lump_sum_rate,
    :pit_advances,
    :social_insurance,
    :voluntary_sickness
  ]
  @sides %{"income" => :income, "expenses" => :expenses}
  @delegation_payments %{"advance" => :advance, "settlement" => :settlement}
  @leave_reasons %{"indisposition" => :indisposition, "rest" => :rest, "other" => :other}

  # The tools that skip a record in payment matching or return it there, and what each acts on.
  @skips %{
    "skip_transaction_for_matching" => {:transaction, true},
    "skip_cost_invoice" => {:cost, true},
    "restore_cost_invoice" => {:cost, false},
    "skip_sales_invoice" => {:sales, true},
    "restore_sales_invoice" => {:sales, false}
  }

  @pair_tools ~w(refuse_payment_match restore_payment_match)

  # The tools that link transfers to an invoice: its kind and the field that tells what is due on it.
  @payment_links %{
    "connect_sales_invoice_transactions" => {:sales, :effective_amount_due},
    "connect_cost_invoice_transactions" => {:cost, :effective_amount}
  }

  @tools Map.keys(@note_kinds) ++
           Map.keys(@skips) ++
           @pair_tools ++
           Map.keys(@payment_links) ++
           ~w(connect_transaction_salary disconnect_transaction_salary
              connect_transaction_delegation disconnect_transaction_delegation set_analysis_entry_category
              set_analysis_entry_project_tags start_session stop_current_session edit_session add_sessions
              mark_workplace create_leave_request update_profile create_sales_invoice_draft update_sales_invoice_draft
              copy_sales_invoice_to_draft create_invoice_draft_from_pro_forma
              create_expected_transaction update_expected_transaction
              restore_expected_transaction delete_expected_transaction delete_cost_invoice delete_sales_invoice_draft
              create_expected_invoice update_expected_invoice skip_expected_invoice delete_expected_invoice
              create_invoice_draft_from_expected_invoice
              create_sales_invoice_client_link revoke_sales_invoice_client_link send_sales_invoice_email
              send_sales_invoice_payment_reminder
              create_sales_invoice_payment_reminder
              sync_bank_accounts add_cost_invoice_from_attachment read_cost_invoice_file_again
              create_counterparty edit_counterparty archive_counterparty unarchive_counterparty
              create_counterparty_third_party edit_counterparty_third_party delete_counterparty_third_party
              create_organization_invite delete_organization_invite change_member_role archive_member
              restore_member accept_leave_request decline_leave_request request_stripe_invoice
              create_project edit_project add_project_members remove_project_members archive_project unarchive_project
              create_tax_year update_tax_year
              confirm_counterparty_categories forget_counterparty_categories
              create_analysis_tag rename_analysis_tag set_analysis_tag_overhead
              skip_overdue_costs restore_skipped_costs
              forget_notes)

  @type record_ref :: {atom(), String.t()}
  @type change ::
          %{
            required(:label) => String.t(),
            required(:from) => String.t() | nil,
            required(:to) => String.t() | nil,
            optional(:nowrap?) => boolean()
          }
          | item_changes()

  @typedoc "The invoice lines a revision changes, adds or removes, and how many it leaves."
  @type item_changes :: %{label: String.t(), items: [item_change()], unchanged: [String.t()]}
  @type item_change ::
          %{kind: :changed, name: String.t(), details: String.t() | nil, fields: [map()]}
          | %{kind: :added | :removed, line: String.t()}

  @doc """
  Whether the tool's approval card lists what will be saved. A refused pair is only its two records,
  so `warning/2` tells what the approval does instead.
  """
  @spec lists_changes?(String.t()) :: boolean()
  def lists_changes?(name), do: name not in @pair_tools

  @doc "Whether the tool's approval card shows field changes."
  @spec covers?(String.t()) :: boolean()
  def covers?(name), do: name in @tools

  @doc """
  What to consider before approving a write that can be approved: what a deletion cannot undo, and
  the saved counterparties a new one may duplicate.
  """
  @spec warning(map(), Scope.t()) :: String.t() | nil
  def warning(%{name: "delete_expected_transaction"}, _scope),
    do: gettext("The expected transaction will be deleted for good. This cannot be undone.")

  def warning(%{name: "delete_expected_invoice"}, _scope),
    do: gettext("The invoice forecast will be deleted for good. An invoice created from it stays.")

  def warning(%{name: "delete_cost_invoice"}, _scope),
    do: gettext("The invoice and its file will be deleted for good, and its payments unlinked. This cannot be undone.")

  def warning(%{name: "skip_overdue_costs"}, _scope) do
    gettext(
      "Firmowid will treat them as settled outside the system: they will leave the inbox, get the status “Skipped” and count as costs in the analysis, and we will not look for their transfers. You can undo it on the invoice page or with the assistant."
    )
  end

  def warning(%{name: "delete_sales_invoice_draft"}, _scope),
    do: gettext("The draft will be deleted for good. This cannot be undone.")

  def warning(%{name: "revoke_sales_invoice_client_link"}, _scope) do
    gettext(
      "The link will stop working for everyone who has it, also in emails already sent and for the invoice's corrections. A link created later will have another address."
    )
  end

  def warning(%{name: "delete_counterparty_third_party"}, _scope) do
    gettext(
      "The relation will be deleted for good: to get it back, add it again. Issued invoices and both counterparties stay as they are."
    )
  end

  def warning(%{name: "create_counterparty", arguments: %{"input" => input}}, scope) do
    %{similar: similar} = input |> new_counterparty(scope) |> duplicates(scope)

    if similar != [] do
      gettext(
        "Possible duplicate, already saved: %{counterparties}. Approve only if this is a different one.",
        counterparties: similar |> Enum.take(3) |> Enum.map_join("; ", &saved_counterparty/1)
      )
    end
  end

  def warning(%{name: "create_organization_invite"}, _scope) do
    gettext(
      "Anyone who has the code can join with this role. After you confirm, the code and the link appear in this conversation for you to pass on. The assistant does not see them."
    )
  end

  def warning(%{name: "delete_organization_invite"}, _scope),
    do: gettext("The invitation will be deleted for good and its code will stop working. This cannot be undone.")

  def warning(%{name: "archive_member"}, _scope) do
    gettext(
      "The person loses access to the company at once, and all its unused invitations are deleted. You can restore the person later, but not the invitations."
    )
  end

  def warning(%{name: "accept_leave_request"}, _scope),
    do: gettext("This decision is final: an approved request cannot be rejected later.")

  def warning(%{name: "decline_leave_request"}, _scope),
    do: gettext("This decision is final: a rejected request cannot be approved later.")

  def warning(%{name: "request_stripe_invoice"}, _scope) do
    gettext(
      "Firmowid will issue a numbered invoice and send it to KSeF. This cannot be undone. If an earlier attempt failed and its cause is still there, no invoice will be issued. A Polish company receives the invoice from KSeF; any other buyer gets it by email once KSeF accepts it, if Stripe has their address. If the payment was refunded, a correction may follow, also sent to KSeF."
    )
  end

  def warning(%{name: name}, _scope) when name in ["create_tax_year", "update_tax_year"],
    do: gettext("After saving, Firmowid recalculates the expected tax and ZUS payments from these settings.")

  def warning(%{name: "send_sales_invoice_email"}, _scope),
    do: gettext("The e-mail leaves as soon as you approve it and cannot be taken back.")

  def warning(%{name: "send_sales_invoice_payment_reminder"}, _scope),
    do: gettext("The payment reminder e-mail goes to the client as soon as you approve it and cannot be taken back.")

  def warning(%{name: "refuse_payment_match"}, _scope) do
    gettext("Firmowid will no longer link or propose this pair. The invoice and the transfer still wait to be settled.")
  end

  def warning(%{name: "restore_payment_match"}, _scope),
    do: gettext("Firmowid will be able to propose and link this pair again.")

  # What the approval does not cover, so that the person knows it before and not after.
  def warning(%{name: "sync_bank_accounts"}, scope) do
    case scope |> BankSync.accounts() |> Enum.reject(&BankSync.startable?/1) do
      [] ->
        nil

      left_out ->
        ngettext(
          "%{count} account left out. %{accounts}",
          "%{count} accounts left out. %{accounts}",
          length(left_out),
          accounts: left_out_accounts(left_out)
        )
    end
  end

  def warning(_call, _scope), do: nil

  @doc """
  How the transfers of a link that can be approved differ from the invoice, or `nil`. It says only what
  a person can check: the score, the name and the date are opinions, and a card that always warns is
  not read. The call comes from `PaymentSteps.follow/2`.
  """
  @spec mismatch(map(), Scope.t()) :: String.t() | nil
  def mismatch(%{name: name, arguments: arguments, card: card}, scope) do
    %{"id" => id, "input" => %{"transaction_ids" => ids}} = arguments
    {kind, due} = Map.fetch!(@payment_links, name)
    on_card = Enum.uniq(for {^id, transaction_id} <- card.links, do: transaction_id)
    loads = [:direction, :signed_amount]

    invoice_loads =
      if kind == :sales,
        do: [:is_cancelled, :is_paid_on_issue],
        else: [:transactions_join_assoc]

    with {:ok, invoice} <- read(kind, id, scope, [due, {:transactions, loads} | invoice_loads]),
         {:ok, transfers} <-
           all(on_card, &read(:transaction, &1, scope, [:sales_invoices, :cost_invoices | loads])) do
      earlier = Enum.reject(invoice.transactions, &({id, &1.id} in card.unlinks))

      payment_mismatch(kind, Map.fetch!(invoice, due), %{
        proposed: Enum.filter(transfers, &(&1.id in ids)),
        linked: Enum.uniq_by(own_parts(earlier, invoice) ++ transfers, & &1.id),
        shared?: Enum.any?(transfers, &pays_another?(&1, id, card)),
        cancelled_unpaid?:
          kind == :sales and earlier == [] and invoice.is_cancelled and
            not invoice.is_paid_on_issue
      })
    else
      :error -> nil
    end
  end

  def mismatch(_call, _scope), do: nil

  @doc """
  Tells each call that e-mails an invoice which invoices the same card e-mails before it: approved
  together, they count towards each other's limits.
  """
  @spec with_earlier_emails([map()]) :: [map()]
  def with_earlier_emails(calls) do
    {calls, _emailed} =
      Enum.map_reduce(calls, [], fn
        %{name: name, arguments: %{"input" => %{"invoice_id" => id}}} = call, emailed
        when name in ["send_sales_invoice_email", "send_sales_invoice_payment_reminder"] ->
          {Map.put(call, :earlier_emails, emailed), [id | emailed]}

        call, emailed ->
          {call, emailed}
      end)

    calls
  end

  @doc "Returns the records a covered write touches and its field changes."
  @spec preview(map(), Scope.t()) ::
          {:ok, [record_ref()], [change()]}
          | {:refused, [record_ref()], String.t() | {String.t(), String.t()}}
          | {:refused, [record_ref()], String.t(), [change()]}
          | :error
          | :unchanged
  def preview(%{name: "send_sales_invoice_email", arguments: arguments} = call, scope),
    do: preview_email(arguments, Map.get(call, :earlier_emails, []), scope)

  def preview(%{name: "send_sales_invoice_payment_reminder", arguments: arguments} = call, scope),
    do: preview_reminder(arguments, Map.get(call, :earlier_emails, []), scope)

  # What the link meets comes from `PaymentSteps.follow/2`.
  def preview(%{name: name, step: step} = call, _scope) when is_map_key(@payment_links, name) do
    {kind, _due} = Map.fetch!(@payment_links, name)

    with %{"id" => id, "input" => %{"transaction_ids" => [_ | _] = ids}} <- call.arguments,
         {:ok, split} <- step do
      {:ok, [{kind, id} | Enum.map(ids, &{:transaction, &1})], payment_split(split)}
    else
      {:error, reason} ->
        %{"id" => id, "input" => %{"transaction_ids" => ids}} = call.arguments

        {:refused, [{kind, id} | Enum.map(ids, &{:transaction, &1})], Gettext.gettext(Firmowid.Gettext, reason)}

      _unreadable ->
        :error
    end
  end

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
    with {:ok, expected} <-
           result(Finances.get_expected_transaction(id, scope: scope, load: [:is_automatic])) do
      changeset =
        Finances.changeset_to_update_manual_expected_transaction(expected, input, scope: scope)

      case planned(changeset, [{:expected, id}], expected_changes(expected, changeset)) do
        {:ok, references, []} -> confirmed(expected, changeset, references)
        plan -> plan
      end
    end
  end

  defp preview("restore_expected_transaction", %{"id" => id}, scope) do
    with {:ok, expected} <- result(Finances.get_expected_transaction(id, scope: scope)) do
      changeset =
        Finances.changeset_to_restore_automatic_expected_transaction(expected, scope: scope)

      planned(changeset, [{:expected, id}], expected_changes(expected, changeset))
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
      case ClientLink.validate_linkable(invoice, scope) do
        :ok ->
          shared_link(invoice, scope)

        {:error, %InvalidArgument{message: reason}} ->
          {:refused, [{:sales, id}], Gettext.gettext(Firmowid.Gettext, reason)}

        {:error, _error} ->
          :error
      end
    end
  end

  # The message has the link, so its card says what the link's own card does.
  defp preview("create_sales_invoice_payment_reminder", %{"input" => %{"invoice_id" => id}}, scope) do
    with {:ok, _invoice} <- read(:sales, id, scope) do
      case PaymentReminder.overdue_invoice(id, scope) do
        {:ok, invoice} ->
          shared_link(invoice, scope)

        {:error, %InvalidArgument{message: reason}} ->
          {:refused, [{:sales, id}], Gettext.gettext(Firmowid.Gettext, reason)}

        {:error, _error} ->
          :error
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

  defp preview("create_counterparty", %{"input" => input}, scope) when is_map(input) do
    changeset = new_counterparty(input, scope)

    with {:ok, owner} <- optional(input["unit_of_id"], &result(get_counterparty(&1, scope))) do
      changes =
        counterparty_changes(nil, changeset) ++
          if(owner, do: [change(gettext("Belongs to"), nil, owner.display_label)], else: [])

      changeset
      |> planned([], changes, counterparty_labels())
      |> refuse_saved(changeset, scope)
    end
  end

  defp preview("edit_counterparty", %{"id" => id, "input" => %{"changes" => changes}}, scope) do
    with {:ok, params} <- listed_fields(changes),
         {:ok, counterparty} <- result(get_counterparty(id, scope)) do
      changeset = Invoicing.changeset_to_update_counterparty(counterparty, params, scope: scope)
      changes = counterparty_changes(counterparty, changeset)

      case planned(changeset, [{:counterparty, id}], changes, counterparty_labels()) do
        {:ok, references, []} -> unchanged(references)
        plan -> refuse_saved(plan, changeset, scope)
      end
    end
  end

  defp preview("archive_counterparty", %{"id" => id}, scope) do
    with {:ok, counterparty} <- result(get_counterparty(id, scope)),
         do:
           archived(
             counterparty,
             {:counterparty, id},
             &Invoicing.changeset_to_archive_counterparty(&1, scope: scope)
           )
  end

  defp preview("unarchive_counterparty", %{"id" => id}, scope) do
    with {:ok, counterparty} <- result(get_counterparty(id, scope)),
         do:
           restored(
             counterparty,
             {:counterparty, id},
             &Invoicing.changeset_to_unarchive_counterparty(&1, scope: scope)
           )
  end

  defp preview("create_counterparty_third_party", %{"input" => %{"buyer_id" => _, "party_id" => _} = input}, scope) do
    with {:ok, buyer} <- result(get_counterparty(input["buyer_id"], scope)),
         {:ok, party} <- result(get_counterparty(input["party_id"], scope)) do
      changeset =
        Invoicing.changeset_to_create_counterparty_third_party(given(input), scope: scope)

      changes = [
        change(gettext("Buyer"), nil, buyer.display_label),
        change(gettext("Third party"), nil, party.display_label)
        | third_party_changes(nil, changeset)
      ]

      changeset
      |> planned([], changes, third_party_labels())
      |> refuse_saved_role(changeset, scope)
    end
  end

  defp preview("edit_counterparty_third_party", %{"id" => id, "input" => %{"changes" => changes}}, scope) do
    with {:ok, params} <- listed_fields(changes),
         {:ok, relation} <- third_party(id, scope) do
      changeset =
        Invoicing.changeset_to_update_counterparty_third_party(relation, params, scope: scope)

      changes = third_party_changes(relation, changeset)

      case planned(changeset, [{:third_party, id}], changes, third_party_labels()) do
        {:ok, references, []} -> unchanged(references)
        plan -> refuse_saved_role(plan, changeset, scope)
      end
    end
  end

  defp preview("delete_counterparty_third_party", %{"id" => id}, scope) do
    with {:ok, relation} <- third_party(id, scope) do
      relation
      |> Invoicing.changeset_to_destroy_counterparty_third_party(scope: scope)
      |> planned([{:third_party, id}], [])
    end
  end

  defp preview("create_project", %{"input" => input}, scope) when is_map(input) do
    with {:ok, client} <- optional(input["counterparty_id"], &result(get_counterparty(&1, scope))),
         {:ok, members} <- members(input["member_ids"] || [], scope) do
      changeset = Project.changeset_to_create(given(input), scope: scope)

      changes = [
        change(gettext("Name"), nil, Ash.Changeset.get_attribute(changeset, :name)),
        change(pgettext("project", "Client"), nil, client && client.display_label),
        change(gettext("Employees"), nil, member_names(members))
      ]

      changeset
      |> planned([], Enum.filter(changes, & &1.to), project_labels())
      |> refuse_former_members(members)
      |> refuse_taken_name(changeset, nil, scope)
    end
  end

  defp preview("edit_project", %{"id" => id, "input" => %{"changes" => changes}}, scope) do
    with {:ok, params} <- listed_fields(changes),
         {:ok, project} <- result(Project.get(id, scope: scope)),
         {:ok, client} <-
           optional(params["counterparty_id"], &result(get_counterparty(&1, scope))) do
      changeset = Project.changeset_to_update(project, params, scope: scope)
      name = change(gettext("Name"), project.name, Ash.Changeset.get_attribute(changeset, :name))

      client =
        if is_map_key(params, "counterparty_id"),
          do:
            change(
              pgettext("project", "Client"),
              client_name(project.counterparty),
              client_name(client)
            ),
          else: change(nil, nil, nil)

      case planned(
             changeset,
             [{:project, id}],
             Enum.reject([name, client], &(&1.from == &1.to)),
             project_labels()
           ) do
        {:ok, references, []} -> unchanged(references)
        plan -> refuse_taken_name(plan, changeset, project, scope)
      end
    end
  end

  defp preview("add_project_members", %{"id" => id, "input" => %{"member_ids" => [_ | _] = ids}}, scope) do
    with {:ok, project} <- result(Project.get(id, scope: scope)),
         {:ok, members} <- members(ids, scope) do
      case Enum.reject(members, &assigned?(project, &1)) do
        [] ->
          unchanged([{:project, id}])

        added ->
          project
          |> Project.changeset_to_add_members(ids, scope: scope)
          |> planned([{:project, id}], [change(gettext("Employees"), nil, member_names(added))])
          |> refuse_former_members(added)
      end
    end
  end

  defp preview("remove_project_members", %{"id" => id, "input" => %{"member_ids" => [_ | _] = ids}}, scope) do
    with {:ok, project} <- result(Project.get(id, scope: scope)),
         {:ok, members} <- members(ids, scope) do
      case Enum.filter(members, &assigned?(project, &1)) do
        [] ->
          unchanged([{:project, id}])

        removed ->
          project
          |> Project.changeset_to_remove_members(ids, scope: scope)
          |> planned([{:project, id}], [change(gettext("Employees"), member_names(removed), nil)])
      end
    end
  end

  defp preview("archive_project", %{"id" => id}, scope) do
    with {:ok, project} <- result(Project.get(id, scope: scope)),
         do: archived(project, {:project, id}, &Project.changeset_to_archive(&1, scope: scope))
  end

  defp preview("unarchive_project", %{"id" => id}, scope) do
    with {:ok, project} <- result(Project.get(id, scope: scope)),
         do: restored(project, {:project, id}, &Project.changeset_to_unarchive(&1, scope: scope))
  end

  defp preview("confirm_counterparty_categories", %{"input" => %{"categories" => [_ | _] = categories}}, scope) do
    with {:ok, items} <- all(categories, &confirmed_category/1),
         {:ok, counterparties} <- counterparties(items, :confirm_counterparties, scope) do
      counterparties
      |> Enum.map(&without_decided_names/1)
      |> Enum.reject(&(&1.names == []))
      |> Enum.map(
        &change(
          analyzed_counterparty(&1),
          confirmed_label(&1) || suggested_label(&1),
          PeriodDetails.category_label(&1.item.category)
        )
      )
      |> decided()
    end
  end

  defp preview("forget_counterparty_categories", %{"input" => %{"counterparties" => [_ | _] = names}}, scope) do
    with {:ok, items} <- all(names, &counterparty_item/1),
         {:ok, counterparties} <- counterparties(items, :forget_counterparties, scope) do
      counterparties
      |> Enum.reject(&(&1.rules == []))
      |> Enum.map(&change(analyzed_counterparty(&1), confirmed_label(&1), suggested_label(&1)))
      |> decided()
    end
  end

  defp preview("create_analysis_tag", %{"input" => input}, scope) when is_map(input) do
    changeset = TagDefinition.changeset_to_create_category(input, scope: scope)
    overhead? = Ash.Changeset.get_attribute(changeset, :overhead)

    changes = [
      change(gettext("Name"), nil, Ash.Changeset.get_attribute(changeset, :name)),
      change(gettext("Type"), nil, tag_type(overhead?))
    ]

    changeset
    |> planned([], changes, %{name: gettext("Name")})
    |> refuse_taken_tag(changeset, scope)
  end

  defp preview("rename_analysis_tag", %{"id" => id, "input" => %{"name" => name}}, scope) do
    with {:ok, tag} <- result(TagDefinition.get_tag_definition(id, scope: scope)) do
      changeset = TagDefinition.changeset_to_rename(tag, name, scope: scope)
      later = Ash.Changeset.get_attribute(changeset, :name)

      if later == tag.name do
        :unchanged
      else
        changeset
        |> planned([], [change(gettext("Name"), tag.name, later)], %{name: gettext("Name")})
        |> refuse_taken_tag(changeset, scope)
      end
    end
  end

  defp preview("set_analysis_tag_overhead", %{"id" => id, "input" => %{"overhead" => overhead}}, scope) do
    with {:ok, overhead?} when is_boolean(overhead?) <- boolean(overhead),
         {:ok, tag} <- result(TagDefinition.get_tag_definition(id, scope: scope)) do
      if tag.overhead == overhead? do
        :unchanged
      else
        tag
        |> TagDefinition.changeset_to_set_overhead(overhead?, scope: scope)
        |> planned([], [change(tag.name, tag_type(tag.overhead), tag_type(overhead?))])
      end
    else
      _invalid -> :error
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

  defp preview("connect_transaction_delegation", %{"id" => id, "input" => input}, scope) do
    with %{"delegation_id" => delegation_id, "delegation_payment" => payment} <- input,
         {:ok, payment} <- Map.fetch(@delegation_payments, payment),
         {:ok, transaction} <- read(:transaction, id, scope),
         {:ok, before} <- business_trip(transaction, scope),
         {:ok, later} <- chosen_trip(transaction, delegation_id, payment, scope) do
      references = [{:transaction, id}]
      changes = trip_changes(before, later) ++ [expected_change(before, later, transaction)]

      cond do
        before && {before.id, before.payment} == {later.id, later.payment} ->
          unchanged(
            references,
            gettext("The transfer is already assigned to this business trip. Reject this proposal.")
          )

        reason = ConnectDelegation.conflict(id, later.id, payment, scope) ->
          {:refused, references, Gettext.gettext(Firmowid.Gettext, reason), Enum.filter(changes, & &1)}

        true ->
          {:ok, references, changes}
      end
    else
      {:refused, _references, _reason} = refusal -> refusal
      _invalid -> :error
    end
  end

  defp preview("disconnect_transaction_delegation", %{"id" => id}, scope) do
    references = [{:transaction, id}]

    with {:ok, transaction} <- read(:transaction, id, scope),
         {:ok, before} <- business_trip(transaction, scope) do
      if before,
        do: {:ok, references, trip_changes(before, nil)},
        else:
          unchanged(
            references,
            gettext("The transfer is not assigned to any business trip. Reject this proposal.")
          )
    end
  end

  # The pair itself is what the call saves, so the card shows both records and no field changes.
  defp preview(name, %{"input" => %{"invoice_id" => invoice_id, "transaction_id" => transaction_id}}, scope)
       when name in @pair_tools do
    with {:ok, kind, invoice} <- read_invoice(invoice_id, scope),
         {:ok, transaction} <- read(:transaction, transaction_id, scope) do
      references = [{kind, invoice.id}, {:transaction, transaction.id}]
      refusals = Refusals.load([invoice], scope)
      refuse? = name == "refuse_payment_match"

      reason =
        if refuse?,
          do: PaymentMatchRefusal.conflict(invoice, transaction),
          else: kept_refusal(refusals, invoice, transaction)

      cond do
        reason -> {:refused, references, Gettext.gettext(Firmowid.Gettext, reason)}
        Refusals.refused?(refusals, invoice, transaction) != refuse? -> {:ok, references, []}
        refuse? -> unchanged(references, already_refused())
        true -> unchanged(references, not_refused())
      end
    end
  end

  # A row for each account the bank will be asked about, from its last synchronization to now.
  defp preview("sync_bank_accounts", _arguments, scope) do
    if Ash.can?({BankAccount, :start_syncs}, scope) do
      accounts = BankSync.accounts(scope)

      case {Enum.filter(accounts, &BankSync.startable?/1), accounts} do
        {[], []} ->
          {:refused, [], gettext("No bank connected")}

        {[], left_out} ->
          {:refused, [],
           gettext("Nothing to synchronize now. %{accounts}",
             accounts: left_out_accounts(left_out)
           )}

        {starting, _all} ->
          {:ok, [],
           for {account, _state} <- starting do
             change(
               bank_account_label(account),
               time(account.latest_successful_sync_at),
               gettext("now")
             )
           end}
      end
    else
      :error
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
         {:ok, definitions} <-
           all(tag_ids, &result(TagDefinition.get_tag_definition(&1, scope: scope))),
         %{valid?: true, arguments: arguments} <-
           EntityTag.input_to_set_entity_project_tags(input, scope: scope) do
      weights = arguments[:weights] || Enum.map(definitions, fn _definition -> nil end)

      planned =
        Enum.zip_with(definitions, weights, fn definition, weight ->
          %EntityTag{
            kind: :project,
            tag_definition_id: definition.id,
            tag_definition: definition,
            weight: weight
          }
        end)

      {:ok, [{entity, id}], [change(gettext("Category"), tags(entry.entity_tags), tags(planned))]}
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

  defp preview("copy_sales_invoice_to_draft", %{"input" => %{"invoice_id" => id} = input}, scope) do
    with {:ok, sale_date} <- parse(&Date.from_iso8601/1, input["sale_date"]),
         {:ok, due_date} <-
           optional(input["due_date"], &parse(fn text -> Date.from_iso8601(text) end, &1)),
         {:ok, copy} <-
           result(SalesInvoiceCopy.draft_input(id, %{sale_date: sale_date, due_date: due_date}, scope)),
         {:ok, draft} <- result(Invoicing.preview_sales_invoice(%{invoice: copy}, scope: scope)) do
      {:ok, [{:sales, id} | counterparty_reference(nil, draft)],
       invoice_changes(nil, draft) ++ settlement_changes(copy.settlement_entries)}
    end
  end

  defp preview("create_invoice_draft_from_pro_forma", %{"input" => %{"pro_forma_id" => id} = input}, scope) do
    with {:ok, sale_date} <- parse(&Date.from_iso8601/1, input["sale_date"]),
         {:ok, due_date} <-
           optional(input["due_date"], &parse(fn text -> Date.from_iso8601(text) end, &1)),
         {:ok, pro_forma} <- result(Invoicing.get_pro_forma(id, scope: scope)) do
      if pro_forma.sales_invoice_id,
        do: {:refused, [], Gettext.gettext(Firmowid.Gettext, ProFormaInvoice.already_invoiced_message())},
        else: pro_forma_draft(pro_forma, %{sale_date: sale_date, due_date: due_date}, scope)
    end
  end

  defp preview("create_expected_invoice", %{"input" => %{"expected_invoice" => input}}, scope) when is_map(input) do
    changeset = Invoicing.changeset_to_create_expected_invoice(input, scope: scope)

    with {:ok, _references, _changes} <- planned(changeset, [], []),
         {:ok, expected} <- Ash.Changeset.apply_attributes(changeset) do
      {:ok, counterparty_reference(nil, expected), expected_invoice_changes(nil, expected, scope)}
    end
  end

  defp preview("update_expected_invoice", %{"id" => id, "input" => %{"expected_invoice" => input}}, scope)
       when is_map(input) do
    with {:ok, saved} <- open_expected_invoice(id, scope),
         changeset = Invoicing.changeset_to_update_expected_invoice(saved, input, scope: scope),
         {:ok, references, _changes} <- planned(changeset, [{:expected_invoice, id}], []),
         {:ok, revised} <- Ash.Changeset.apply_attributes(changeset),
         {:ok, unlinked} <- unlinked_counterparty(saved, revised) do
      linked = counterparty_reference(saved, revised)

      case unlinked ++ expected_invoice_changes(saved, revised, scope) do
        [] when linked == [] -> unchanged(references)
        changes -> {:ok, references ++ linked, changes}
      end
    end
  end

  defp preview("skip_expected_invoice", %{"id" => id}, scope) do
    with {:ok, _expected} <- open_expected_invoice(id, scope) do
      {:ok, [{:expected_invoice, id}], [change(gettext("Status"), gettext("Forecast"), gettext("Skipped"))]}
    end
  end

  defp preview("delete_expected_invoice", %{"id" => id}, scope) do
    with {:ok, _expected} <- result(Invoicing.get_expected_invoice(id, scope: scope)),
         do: {:ok, [{:expected_invoice, id}], []}
  end

  defp preview("create_invoice_draft_from_expected_invoice", %{"input" => %{"expected_invoice_id" => id}}, scope) do
    with {:ok, expected} <-
           open_expected_invoice(id, scope, &ExpectedInvoice.unissuable_message/1),
         data = ExpectedToInvoice.draft_input(expected),
         {:ok, draft} <- result(Invoicing.preview_sales_invoice(%{invoice: data}, scope: scope)) do
      {:ok, [{:expected_invoice, id} | counterparty_reference(nil, draft)],
       invoice_changes(nil, draft) ++ settlement_changes(data.settlement_entries)}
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
        keeps_unshown?(saved, input) -> {:refused, [{:sales, id}], unshown_reason()}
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
         {:ok, transaction} <- optional(input["transaction_id"], &read(:transaction, &1, scope)),
         {:ok, replaced} <-
           optional(
             input["replaces_file_id"],
             &result(Blobs.get_unread_cost_file(&1, scope: scope))
           ) do
      {:ok, if(transaction, do: [{:transaction, transaction.id}], else: []),
       [
         change(gettext("File"), replaced && replaced.original_filename, attachment.file_name),
         transaction &&
           change(gettext("Transfer"), nil, gettext("linked if the invoice matches it"))
       ]}
    end
  end

  defp preview("read_cost_invoice_file_again", %{"id" => id}, scope) do
    with {:ok, file} <- result(Blobs.get_unread_cost_file(id, scope: scope)),
         do: {:ok, [], [change(gettext("File"), nil, file.original_filename)]}
  end

  defp preview("create_organization_invite", %{"input" => input}, scope) when is_map(input) do
    changeset = Core.changeset_to_create_invite(input, scope: scope)
    role = Ash.Changeset.get_attribute(changeset, :role)

    if changeset.valid? and not Core.can_create_invite?(scope, input),
      do: {:refused, [], gettext("You are working as another person, so you cannot invite anyone to their company.")},
      else:
        planned(
          changeset,
          [],
          role_changes(nil, role) ++ [change(gettext("Valid for"), nil, gettext("7 days"))]
        )
  end

  defp preview("delete_organization_invite", %{"id" => id}, scope) do
    with {:ok, invite} <- result(Core.get_invite(id, scope: scope)) do
      if invite.consumed_at do
        {:refused, [],
         gettext("Someone has already joined with this invitation. To take away their access, archive the person.")}
      else
        {:ok, [],
         [
           change(gettext("Role"), UserRole.label(invite.role), nil),
           change(gettext("Created"), time(invite.inserted_at), nil),
           change(gettext("Valid until"), time(invite.expires_at), nil)
         ]}
      end
    end
  end

  defp preview("change_member_role", %{"id" => id, "input" => input}, scope) when is_map(input) do
    with {:ok, member} <- result(Core.get_member(id, scope: scope)) do
      changeset = Core.changeset_to_update_member_role(member, input, scope: scope)
      role = Ash.Changeset.get_attribute(changeset, :role)

      cond do
        reason = protected_member(member, scope) -> {:refused, [{:employee, id}], reason}
        changeset.valid? and role == member.role -> unchanged([{:employee, id}])
        true -> planned(changeset, [{:employee, id}], role_changes(member.role, role))
      end
    end
  end

  defp preview("archive_member", %{"id" => id}, scope) do
    with {:ok, member} <- result(Core.get_member(id, scope: scope)) do
      cond do
        reason = protected_member(member, scope) ->
          {:refused, [{:employee, id}], reason}

        member.archived_at ->
          unchanged([{:employee, id}])

        true ->
          {:ok, [{:employee, id}],
           [
             change(
               gettext("Status"),
               pgettext("member", "Active"),
               pgettext("member", "Archived")
             )
           ]}
      end
    end
  end

  defp preview("restore_member", %{"id" => id}, scope) do
    with {:ok, member} <- result(Core.get_member(id, scope: scope)) do
      cond do
        is_nil(member.archived_at) ->
          unchanged([{:employee, id}])

        reason = protected_member(member, scope) ->
          {:refused, [{:employee, id}], reason}

        true ->
          {:ok, [{:employee, id}],
           [
             change(
               gettext("Status"),
               pgettext("member", "Archived"),
               pgettext("member", "Active")
             )
             | role_changes(nil, member.role)
           ]}
      end
    end
  end

  defp preview("accept_leave_request", %{"id" => id}, scope), do: leave_decision(id, :accepted, scope)

  defp preview("decline_leave_request", %{"id" => id}, scope), do: leave_decision(id, :declined, scope)

  defp preview("request_stripe_invoice", %{"id" => id}, scope) do
    with {:ok, payment} <- result(Invoicing.get_stripe_payment(id, scope: scope)) do
      case payment.status do
        status when status in [:skipped, :failed] ->
          {:ok, [],
           [
             change(
               gettext("Payment"),
               nil,
               to_string(Money.new(payment.currency, payment.amount))
             ),
             change(gettext("Payment date"), nil, time(payment.paid_at)),
             change(
               gettext("Invoice"),
               missing_invoice(payment),
               gettext("Issued and sent to KSeF")
             )
           ]}

        :invoiced ->
          {:refused, [], gettext("This payment already has an invoice.")}

        :pending ->
          {:refused, [], gettext("The invoice of this payment is already being issued.")}

        :untaxed ->
          {:refused, [], gettext("No invoice: Stripe charged no VAT, set the tax in Stripe and issue it by hand")}
      end
    end
  end

  defp preview("create_tax_year", %{"input" => input}, scope) when is_map(input) do
    changeset = Taxes.changeset_to_create_tax_year(input, scope: scope)

    with {:ok, years} <- result(Taxes.list_tax_years(%{}, scope: scope)) do
      if changeset.valid? and
           Enum.any?(years, &(&1.year == Ash.Changeset.get_attribute(changeset, :year))),
         do:
           {:refused, [], gettext("The tax settings of this year are already saved. Ask the assistant to change them.")},
         else: tax_year_changes(changeset, nil, scope)
    end
  end

  defp preview("update_tax_year", %{"id" => id, "input" => input}, scope) when is_map(input) do
    with {:ok, years} <- result(Taxes.list_tax_years(%{}, scope: scope, load: [:partners])),
         %{} = saved <- Enum.find(years, :error, &(&1.id == id)) do
      saved
      |> Taxes.changeset_to_update_tax_year(input, scope: scope)
      |> tax_year_changes(saved, scope)
    end
  end

  # Only what the action will change: a cost paid or put aside since the assistant listed them stays out.
  defp preview(name, %{"input" => %{"refs" => refs} = input}, scope)
       when name in ["skip_overdue_costs", "restore_skipped_costs"] and is_list(refs) do
    {action, state} =
      if name == "skip_overdue_costs",
        do: {:skip_in_inbox, :waiting},
        else: {:restore_skipped, :skipped}

    # Checked first: reading the inbox raises for a role that may no longer see the company's costs.
    if Ash.can?({CostInvoice, action}, scope) do
      case InboxCosts.chosen_ids(state, refs, scope) do
        [] -> unchanged([])
        ids -> name |> inbox_costs_input(input, scope) |> planned(Enum.map(ids, &{:cost, &1}), [])
      end
    else
      :error
    end
  end

  # A note's id that is gone or not the user's makes the card unavailable.
  defp preview("forget_notes", %{"note_ids" => ids}, scope) when is_list(ids) do
    with {:ok, notes} <-
           result(Assistant.list_notes(%{ids: ids, level: 0}, scope: scope, page: false)),
         true <- length(notes) == length(Enum.uniq(ids)) do
      {:ok, [],
       Enum.map(notes, &change(gettext("Note"), &1.text, nil)) ++
         [change(gettext("Messages until now"), nil, gettext("will not become notes"))]}
    else
      _missing -> :error
    end
  end

  defp preview(_name, _arguments, _scope), do: :error

  defp inbox_costs_input("skip_overdue_costs", input, scope),
    do: Invoicing.input_to_skip_inbox_costs(input["refs"], input["explanation"], scope: scope)

  defp inbox_costs_input("restore_skipped_costs", input, scope),
    do: Invoicing.input_to_restore_skipped_costs(input["refs"], scope: scope)

  defp pro_forma_draft(pro_forma, dates, scope) do
    data = ProFormaToInvoice.draft_input(pro_forma, dates)

    with {:ok, draft} <- result(Invoicing.preview_sales_invoice(%{invoice: data}, scope: scope)) do
      {:ok, counterparty_reference(nil, draft),
       [change(gettext("Pro forma"), nil, pro_forma.number) | invoice_changes(nil, draft)] ++
         settlement_changes(data.settlement_entries)}
    end
  end

  defp open_expected_invoice(id, scope, refusal \\ &ExpectedInvoice.closed_message/1) do
    with {:ok, expected} <-
           result(
             Invoicing.get_expected_invoice(id,
               scope: scope,
               load: [:recurring_invoice, counterparty: [:display_label]]
             )
           ) do
      case refusal.(expected) do
        nil ->
          {:ok, expected}

        message ->
          {:refused, [{:expected_invoice, id}], Gettext.gettext(Firmowid.Gettext, message)}
      end
    end
  end

  defp expected_invoice_changes(saved, revised, scope) do
    [before, later] = Enum.map([saved, revised], &(&1 && expected_document(&1, scope)))

    [entries, later_entries] = Enum.map([saved, revised], &settlement/1)
    [amount, later_amount] = Enum.map([saved, revised], &(&1 && to_string(&1.amount)))

    invoice_changes(before, later) ++
      for(entry <- entries -- later_entries, do: settlement_change(entry, :from)) ++
      for(entry <- later_entries -- entries, do: settlement_change(entry, :to)) ++
      if(amount == later_amount,
        do: [],
        else: [change(pgettext("sales invoice settlement", "Amount due"), amount, later_amount)]
      )
  end

  # The sale date follows the planned day, which the card shows as the issue date.
  defp expected_document(expected, scope), do: %{Document.build(expected, scope) | sale_date: nil}

  defp settlement(nil), do: []

  defp settlement(%{settlement_entries: entries}),
    do: Enum.map(entries, &%{kind: &1.kind, amount: Decimal.normalize(&1.amount), reason: &1.reason})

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

  defp shared_link(invoice, scope) do
    {references, linked?} = client_link(invoice, scope)

    link =
      if linked?,
        do: gettext("The existing link, shown in the chat"),
        else: gettext("A new link. Anyone who has it opens the invoice without signing in.")

    {:ok, references, [change(gettext("Client link"), nil, link)]}
  end

  # A correction shares the link of the invoice it corrects, so its card names that invoice too.
  defp client_link(invoice, scope) do
    root = SalesInvoiceChain.root_invoice(invoice, scope: scope)
    {Enum.uniq([{:sales, invoice.id}, {:sales, root.id}]), not is_nil(root.share_token)}
  end

  # The action checks the partners only while it saves them, so the card checks them by the same
  # rules: each partner's own, then the ones of the legal form.
  defp tax_year_changes(changeset, saved, scope) do
    saved_partners = if saved, do: saved.partners, else: []

    with {:ok, year} <- tax_settings(changeset),
         {:ok, partners} <-
           all(
             Ash.Changeset.get_argument(changeset, :partners),
             &tax_partner(&1, saved_partners, scope)
           ),
         {:ok, partners} <- unique_partners(partners),
         {:ok, organization} <- result(Core.get_organization(scope.tenant, scope: scope)),
         nil <- FitLegalForm.partners_error(organization.legal_form, partners),
         {:ok, partner_changes} <- partner_changes(saved_partners, partners, scope) do
      case setting_changes(saved, year, @tax_year_settings, "") ++ partner_changes do
        [] -> unchanged([])
        changes -> {:ok, [], [change(gettext("Tax year"), nil, to_string(year.year)) | changes]}
      end
    else
      message when is_binary(message) ->
        {:refused, [], Gettext.gettext(Firmowid.Gettext, message)}

      error ->
        error
    end
  end

  defp tax_partner(%{"member_id" => member_id} = partner, saved, scope) do
    with {:ok, member_id} <- Ecto.UUID.cast(member_id) do
      case Enum.find(saved, &(&1.member_id == member_id)) do
        nil ->
          partner |> Partner.changeset_to_create(scope: scope) |> tax_settings()

        current ->
          current
          |> Partner.changeset_to_update(Map.delete(partner, "member_id"), scope: scope)
          |> tax_settings()
      end
    end
  end

  defp tax_partner(_partner, _saved, _scope), do: :error

  # The settings as saving would leave them, or the first rule they break. A value that is not one of
  # the setting's own makes the card unavailable.
  defp tax_settings(%{valid?: true} = changeset), do: Ash.Changeset.apply_attributes(changeset)

  defp tax_settings(%{errors: errors, invalid_keys: invalid_keys}) do
    if Enum.all?(
         errors,
         &(is_struct(&1, InvalidAttribute) and not MapSet.member?(invalid_keys, &1.field))
       ),
       do: List.last(errors).message,
       else: :error
  end

  defp unique_partners(partners) do
    if partners == Enum.uniq_by(partners, & &1.member_id), do: {:ok, partners}, else: :error
  end

  defp partner_changes(saved, later, scope) do
    ids = Enum.uniq(Enum.map(saved, & &1.member_id) ++ Enum.map(later, & &1.member_id))

    with {:ok, changes} <- all(ids, &partner_change(&1, saved, later, scope)),
         do: {:ok, Enum.concat(changes)}
  end

  defp partner_change(member_id, saved, later, scope) do
    [from, to] =
      Enum.map([saved, later], fn partners ->
        Enum.find(partners, &(&1.member_id == member_id))
      end)

    with {:ok, member} <- result(Core.get_member(member_id, scope: scope, load: [:display_name])) do
      if to,
        do: {:ok, setting_changes(from, to, @partner_settings, "#{member.display_name} · ")},
        else: {:ok, [change(member.display_name, gettext("Partner"), nil)]}
    end
  end

  defp setting_changes(from, to, settings, prefix) do
    settings
    |> Enum.map(fn setting ->
      [from, to] = Enum.map([from, to], &(&1 && setting_value(setting, Map.fetch!(&1, setting))))
      change(prefix <> TaxSettings.setting_label(setting), from, to)
    end)
    |> Enum.reject(&(&1.from == &1.to))
  end

  defp setting_value(_setting, nil), do: nil
  defp setting_value(setting, value), do: TaxSettings.value_label(setting, value)

  # The reason and the note are for the admin's decision: the tool's result leaves them out, as they
  # may tell about someone's health.
  defp leave_decision(id, decision, scope) do
    with {:ok, request} <- result(Timetracker.get_leave_request(id, scope: scope)) do
      references = [{:employee, request.member_id}]

      cond do
        request.status == decision ->
          unchanged(references)

        request.status != :pending ->
          {:refused, references, Gettext.gettext(Firmowid.Gettext, LeaveRequest.already_decided_message())}

        decision == :declined and request.category != :leave ->
          {:refused, references, gettext("An absence can only be approved, not rejected.")}

        true ->
          {:ok, references,
           [
             change(
               gettext("Period"),
               nil,
               "#{date(request.starts_on)}–#{date(request.ends_on)}"
             ),
             change(gettext("Leave type"), nil, LeavePresentation.reason_label(request.reason)),
             blank(request.note) && change(gettext("Note"), nil, request.note),
             change(
               gettext("Status"),
               LeavePresentation.status_label(:pending),
               LeavePresentation.status_label(decision)
             )
           ]}
      end
    end
  end

  defp missing_invoice(%{status: :skipped}), do: gettext("No invoice")

  defp missing_invoice(%{status: :failed, error: error}),
    do: [gettext("The invoice could not be issued"), blank(error)] |> Enum.filter(& &1) |> Enum.join(": ")

  defp preview_email(%{"input" => %{"invoice_id" => id, "recipient_email" => requested}}, earlier, scope)
       when is_binary(requested) do
    with {:ok, invoice} <- read(:sales, id, scope, [:email_deliveries, :given_correction_shares]) do
      with {:ok, email} <- SendInvoiceEmail.recipient(invoice, requested, scope),
           :ok <- SendInvoiceEmail.limit(invoice, earlier, scope) do
        {:ok, [{:sales, id}],
         Enum.reject(
           [
             change(gettext("Recipient"), nil, email),
             change(gettext("Message"), nil, email_content(invoice)),
             sent_before(invoice.email_deliveries)
           ],
           &is_nil/1
         )}
      else
        {:refused, reason} ->
          {:refused, [{:sales, id}], Gettext.gettext(Firmowid.Gettext, reason)}

        {:limited, reason} ->
          {:refused, [{:sales, id}], reason}

        {:error, _error} ->
          :error
      end
    end
  end

  defp preview_email(_arguments, _earlier, _scope), do: :error

  defp email_content(invoice) do
    if SalesInvoice.collective_correction?(invoice),
      do: gettext("The invoice in PDF"),
      else: gettext("The invoice in PDF and the client link")
  end

  defp preview_reminder(%{"input" => %{"invoice_id" => id, "recipient_email" => requested}}, earlier, scope)
       when is_binary(requested) do
    case PaymentReminder.overdue_invoice(id, scope) do
      {:ok, invoice} ->
        with {:ok, email} <- SendInvoiceEmail.recipient(invoice, requested, scope),
             :ok <- SendPaymentReminder.sent_today(invoice, email, scope),
             :ok <- SendPaymentReminder.limit(invoice, earlier, scope) do
          {:ok, [{:sales, id}],
           Enum.reject(
             [
               change(gettext("Recipient"), nil, email),
               change(
                 gettext("Amount left to pay"),
                 nil,
                 invoice.outstanding_amount && Money.to_string!(invoice.outstanding_amount)
               ),
               already_paid(invoice)
             ],
             &is_nil/1
           )}
        else
          {:refused, reason} ->
            {:refused, [{:sales, id}], Gettext.gettext(Firmowid.Gettext, reason)}

          {:limited, reason} ->
            {:refused, [{:sales, id}], reason}

          {:error, _error} ->
            :error
        end

      {:error, %InvalidArgument{message: reason}} ->
        {:refused, [{:sales, id}], Gettext.gettext(Firmowid.Gettext, reason)}

      {:error, _error} ->
        :error
    end
  end

  defp preview_reminder(_arguments, _earlier, _scope), do: :error

  # How the money is split, when the transfer or the invoice is not used up. Nothing for links that stay
  # as they are. A transfer that settles the invoice whole has no part, so the
  # total beside it is not known, but what an existing link gains is.
  defp payment_split(%{parts: parts, left: left, invoice: invoice}) do
    parts =
      Enum.map(parts, fn {transaction, part} ->
        %{
          own: AssignTransferAmounts.own_part(transaction, invoice),
          part: part,
          amount: Money.abs(transaction.amount)
        }
      end)

    known? = Enum.all?(parts, & &1.part)
    shown = if known?, do: parts, else: Enum.filter(parts, &(&1.own && &1.part))

    if Enum.all?(shown, &(&1.own && Money.equal?(&1.own, &1.part))),
      do: [],
      else:
        Enum.filter(
          [paid_change(shown), if(known?, do: left_change(invoice.outstanding_amount, left))],
          & &1
        )
  end

  defp paid_change(parts) do
    before = parts |> Enum.map(& &1.own) |> Enum.reject(&is_nil/1) |> total()

    if before || Enum.any?(parts, &(not Money.equal?(&1.part, &1.amount))),
      do: change(gettext("Pays this invoice"), before, parts |> Enum.map(& &1.part) |> total())
  end

  defp left_change(before, left) do
    if Money.positive?(left),
      do: change(gettext("Amount left to pay"), Money.to_string!(before), Money.to_string!(left))
  end

  defp total([]), do: nil
  defp total(amounts), do: amounts |> Enum.reduce(&Money.add!/2) |> Money.to_string!()

  # What the linked transfers already paid, shown only when the invoice is partly paid.
  defp already_paid(%{outstanding_amount: %Money{} = left, effective_amount_due: %Money{} = total}) do
    if (left.currency == total.currency and Decimal.positive?(left.amount)) &&
         Decimal.compare(left.amount, total.amount) == :lt do
      received = Money.new!(total.currency, Decimal.sub(total.amount, left.amount))
      change(gettext("Already received"), nil, Money.to_string!(received))
    end
  end

  defp already_paid(_invoice), do: nil

  # Sending an invoice again is allowed, so the card tells that the buyer has it already.
  defp sent_before(deliveries) do
    sent =
      for %{status: :sent, sent_at: %DateTime{}, sales_invoice_third_party_id: nil} = delivery <-
            deliveries,
          delivery.delivery_type != :reminder,
          do: delivery

    if sent != [] do
      last = Enum.max_by(sent, & &1.sent_at, DateTime)
      change(gettext("Already sent"), nil, "#{time(last.sent_at)} · #{last.recipient_email}")
    end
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

  defp role_changes(before, role) do
    [
      change(gettext("Role"), before && UserRole.label(before), UserRole.label(role)),
      change(gettext("What this role can do"), nil, UserRole.description(role))
    ]
  end

  # The people the member policies and actions protect, with the reason for the card; a refusal by
  # a policy carries none.
  defp protected_member(member, scope) do
    cond do
      member.user_id == scope.actor.id ->
        gettext("You cannot change your own role or archive yourself. Another admin can do it.")

      is_nil(member.user_id) ->
        gettext("This person's account was deleted, so their access cannot be changed.")

      member.user_id == Core.get_organization!(scope.tenant, scope: scope).owner_id ->
        gettext("This person owns the company, so their role cannot be changed and they cannot be archived.")

      true ->
        nil
    end
  end

  # The card's heading and text; the assistant is told the text once the plan is rejected.
  defp unshown_reason do
    {gettext("You cannot approve this change"),
     gettext(
       "We are not sure what exactly will change in the invoice's lines. Nothing on the invoice has changed. Click “Reject” and tell the assistant again what you want to change."
     )}
  end

  # Lines given beside `input` may carry their ids. The revision then updates the saved line and
  # keeps what the call leaves out, and updates one line twice when two carry its id, while the
  # preview builds every line anew. It also takes a line as JSON text, which no id is read from
  # here. Lines inside `input` lose their ids, and are replaced.
  defp keeps_unshown?(_saved, %{"input" => %{"sales_invoice_items" => _}}), do: false

  defp keeps_unshown?(saved, %{"sales_invoice_items" => lines}) when is_list(lines) do
    stored = Map.new(saved.sales_invoice_items, &{&1.id, &1})
    matched = for %{} = line <- lines, item = stored[line_id(line)], do: {item, line}

    not Enum.all?(lines, &is_map/1) or
      matched != Enum.uniq_by(matched, fn {item, _line} -> item.id end) or
      Enum.any?(matched, fn {item, line} -> omits_kept?(item, line) end)
  end

  defp keeps_unshown?(_saved, _input), do: false

  # Cast as the revision casts it before matching, so an id in capitals is the same id.
  defp line_id(line) do
    %{type: type, constraints: constraints} = Info.attribute(SalesInvoiceItem, :id)

    case Ash.Type.cast_input(type, line["id"], constraints) do
      {:ok, id} -> id
      _invalid -> nil
    end
  end

  defp omits_kept?(item, line) do
    (not is_map_key(line, "discount") and not is_nil(item.discount) and
       not Decimal.eq?(item.discount, 0)) or
      (not is_map_key(line, "gtu") and not is_nil(item.gtu)) or
      (not is_map_key(line, "annex_15") and item.annex_15 == true)
  end

  # Keeps the record on the card, so that a plan of several calls shows which one is needless.
  defp unchanged(references, reason \\ gettext("This changes nothing. Reject this proposal.")),
    do: {:refused, references, reason}

  defp left_out_accounts(entries) do
    Enum.map_join(entries, "; ", fn {account, state} ->
      "#{bank_account_label(account)}: #{left_out_reason(state, account)}"
    end)
  end

  defp left_out_reason(:synchronizing, _account), do: gettext("already synchronizing")

  defp left_out_reason(:fresh, account), do: gettext("fetched at %{time}", time: hour(account.latest_successful_sync_at))

  defp left_out_reason(:bank_limit, account),
    do: gettext("bank's daily limit used up until %{time}", time: time(account.sync_limited_until))

  defp left_out_reason(:paused_by_plan, _account), do: gettext("paused by the plan")
  defp left_out_reason(:disconnected, _account), do: gettext("disconnected")

  defp bank_account_label(account), do: "#{account.name || account.institution_name} · #{account.currency}"

  defp planned(changeset, references, changes, labels \\ %{})

  defp planned(%{valid?: true}, references, changes, _labels), do: {:ok, references, changes}

  # Only the action's own validations explain themselves to the user; a value that does not cast
  # is a malformed call.
  defp planned(%{errors: errors}, references, _changes, labels) do
    case Enum.find(errors, &refusal?/1) do
      nil -> :error
      error -> {:refused, references, refusal(error, labels)}
    end
  end

  defp refusal?(%InvalidChanges{}), do: true

  defp refusal?(%InvalidAttribute{message: message}), do: is_binary(message) and message != "is invalid"

  defp refusal?(_error), do: false

  # A field's message may continue its label, as it does in a form.
  defp refusal(%InvalidAttribute{field: field, message: message, vars: vars}, labels) do
    message = Inputs.translate_error({message, vars})
    if label = labels[field], do: "#{label}: #{message}", else: message
  end

  defp refusal(%{message: message}, _labels), do: Gettext.gettext(Firmowid.Gettext, message)

  defp archived(%{archived_at: nil} = record, reference, changeset),
    do: planned(changeset.(record), [reference], [change(gettext("Status"), gettext("active"), gettext("archived"))])

  defp archived(_record, reference, _changeset), do: unchanged([reference])

  defp restored(%{archived_at: nil}, reference, _changeset), do: unchanged([reference])

  defp restored(record, reference, changeset),
    do: planned(changeset.(record), [reference], [change(gettext("Status"), gettext("archived"), gettext("active"))])

  defp project_labels, do: %{name: gettext("Name"), counterparty_id: pgettext("project", "Client")}

  defp client_name(nil), do: nil
  defp client_name(counterparty), do: counterparty.display_label

  defp members(ids, scope) when is_list(ids) do
    ids |> Enum.uniq() |> all(&result(Core.get_member(&1, scope: scope, load: [:display_name])))
  end

  defp members(_ids, _scope), do: :error

  defp member_names(members), do: Enum.map_join(members, ", ", & &1.display_name)

  defp assigned?(project, member), do: Enum.any?(project.members, &(&1.id == member.id))

  # The project's form offers only the people who still work in the company.
  defp refuse_former_members({:ok, references, _changes} = plan, members) do
    # A membership without a user is left after a deleted account.
    case Enum.filter(members, &(&1.archived_at || is_nil(&1.user_id))) do
      [] ->
        plan

      former ->
        {:refused, references, gettext("No longer works in the company: %{people}.", people: member_names(former))}
    end
  end

  defp refuse_former_members(failure, _members), do: failure

  defp refuse_taken_name(plan, %{attributes: attributes}, _project, _scope) when not is_map_key(attributes, :name),
    do: plan

  # Only saving checks that the names are free, and a project's tag carries its name.
  defp refuse_taken_name({:ok, references, _changes} = plan, changeset, project, scope) do
    name = Ash.Changeset.get_attribute(changeset, :name)
    taken = Ash.Query.filter(Project, name == ^name)

    with {:ok, projects} <- result(Project.read(scope: scope, query: taken)),
         {:ok, tags} <- result(TagDefinition.list_tag_definitions(scope: scope)) do
      cond do
        Enum.any?(projects, &(is_nil(project) or &1.id != project.id)) ->
          {:refused, references, gettext("A project with this name already exists, perhaps in the archive.")}

        Enum.any?(
          tags,
          &(&1.name == name and (is_nil(project) or project.tag_definition_id not in [nil, &1.id]))
        ) ->
          {:refused, references, gettext("An analysis category already has this name. Choose another one.")}

        true ->
          plan
      end
    end
  end

  defp refuse_taken_name(failure, _changeset, _project, _scope), do: failure

  defp counterparty_item(%{"side" => side, "counterparty_name" => name}) when is_binary(name) do
    with {:ok, side} <- Map.fetch(@sides, side), do: {:ok, %{side: side, counterparty_name: name}}
  end

  defp counterparty_item(_malformed), do: :error

  defp confirmed_category(%{"category" => category} = input) do
    with {:ok, item} <- counterparty_item(input) do
      case Enum.find(
             IndustryTemplate.all_categories(item.side),
             &(Atom.to_string(&1) == category)
           ) do
        nil ->
          {:refused, [],
           gettext("The chosen category does not fit the side of %{counterparty}: %{side}.",
             counterparty: item.counterparty_name,
             side: side_label(item.side)
           )}

        category ->
          {:ok, Map.put(item, :category, category)}
      end
    end
  end

  defp confirmed_category(_malformed), do: :error

  # Checked first: reading the analysis raises for a role that may no longer see it.
  defp counterparties(items, action, scope) do
    if Ash.can?({CounterpartyCategory, action}, scope.actor, tenant: scope.tenant) do
      case CounterpartyCategories.find_all(items, scope) do
        {:ok, counterparties} ->
          {:ok, counterparties}

        {:error, {:not_found, name}} ->
          {:refused, [],
           gettext(
             "The analysis has no entries of %{counterparty} on this side this year or last.",
             counterparty: name
           )}

        {:error, {:repeated, name}} ->
          {:refused, [], gettext("%{counterparty} is on the list more than once.", counterparty: name)}
      end
    else
      :error
    end
  end

  # The names show how far the decision reaches: the analysis joins them into one counterparty.
  defp analyzed_counterparty(%{item: item, names: names}), do: "#{Enum.join(names, ", ")} · #{side_label(item.side)}"

  defp side_label(:income), do: gettext("Income")
  defp side_label(:expenses), do: gettext("Costs")

  defp confirmed_label(%{rules: []}), do: nil

  defp confirmed_label(%{rules: rules}),
    do: rules |> Enum.max_by(& &1.updated_at, DateTime) |> then(&PeriodDetails.category_label(&1.category))

  # A counterparty that got another name after the decision has the category under the old one only.
  defp without_decided_names(%{item: item, names: names, rules: rules} = counterparty) do
    if rules != [] and Enum.all?(rules, &(&1.category == item.category)) do
      decided = MapSet.new(rules, &CategoryReview.key(&1.counterparty_name))
      %{counterparty | names: Enum.reject(names, &(CategoryReview.key(&1) in decided)), rules: []}
    else
      counterparty
    end
  end

  # Without entries this year or last there is no telling what older ones go back to.
  defp suggested_label(%{groups: []}), do: nil

  defp suggested_label(counterparty) do
    case counterparty
         |> CounterpartyCategories.suggestions()
         |> Enum.reject(&is_nil/1) do
      [] ->
        gettext("Uncategorized")

      suggestions ->
        gettext("%{category} (suggestion)",
          category: Enum.map_join(suggestions, ", ", &PeriodDetails.category_label/1)
        )
    end
  end

  defp decided([]), do: :unchanged
  defp decided(changes), do: {:ok, [], changes}

  defp tag_type(true), do: gettext("Company function")
  defp tag_type(_overhead), do: gettext("Ordinary category")

  # Only saving checks that the name is free.
  defp refuse_taken_tag({:ok, references, _changes} = plan, changeset, scope) do
    name = Ash.Changeset.get_attribute(changeset, :name)

    with {:ok, tags} <- result(TagDefinition.list_tag_definitions(scope: scope)) do
      if Enum.any?(tags, &(&1.name == name)),
        do: {:refused, references, gettext("An analysis category already has this name. Choose another one.")},
        else: plan
    end
  end

  defp refuse_taken_tag(failure, _changeset, _scope), do: failure

  # A strict tool schema makes the model send null for a field it leaves out.
  defp given(input), do: Map.reject(input, fn {_field, value} -> is_nil(value) end)

  # The changes of `Firmowid.Core.Actions.EditListedFields` as the update's input.
  defp listed_fields([_ | _] = changes) do
    with {:ok, pairs} <-
           all(changes, fn
             %{"field" => field} = change when is_binary(field) ->
               with {:ok, value} <- text(change["value"]), do: {:ok, {field, value}}

             _malformed ->
               :error
           end),
         do: {:ok, Map.new(pairs)}
  end

  defp listed_fields(_changes), do: :error

  defp get_counterparty(id, scope), do: Invoicing.get_counterparty(id, scope: scope, load: [:display_label])

  defp new_counterparty(input, scope), do: Invoicing.changeset_to_create_counterparty(given(input), scope: scope)

  defp duplicates(changeset, scope) do
    {:ok, given} = Ash.Changeset.apply_attributes(changeset, force?: true)
    CounterpartyDetection.duplicates(given, scope)
  end

  # The database keeps identifiers unique, so the card tells before the approved call would fail.
  defp refuse_saved({:ok, references, _changes} = plan, changeset, scope) do
    case duplicates(changeset, scope) do
      %{same: nil} ->
        plan

      %{same: saved} ->
        {:refused, references,
         gettext("A counterparty with this number is already saved: %{counterparty}.",
           counterparty: saved_counterparty(saved)
         )}
    end
  end

  defp refuse_saved(failure, _changeset, _scope), do: failure

  defp saved_counterparty(counterparty) do
    details =
      Enum.reject(
        [counterparty.tax_id, counterparty.archived_at && gettext("archived")],
        &(&1 in [nil, ""])
      )

    if details == [],
      do: counterparty.display_label,
      else: "#{counterparty.display_label} (#{Enum.join(details, ", ")})"
  end

  defp counterparty_labels do
    %{
      type: gettext("Type"),
      full_name: pgettext("counterparty", "Full name"),
      given_name: gettext("First name"),
      surname: gettext("Last name"),
      display_name: gettext("Display name"),
      tax_id: gettext("Tax identifier"),
      internal_id: gettext("Internal ID (IDWew)"),
      pesel: gettext("PESEL"),
      krs: gettext("KRS number"),
      regon: "REGON",
      address: gettext("Address"),
      country: gettext("Country"),
      is_different_mail_address: gettext("Different correspondence address"),
      mail_address: gettext("Correspondence address"),
      mail_country: gettext("Correspondence country"),
      email: gettext("Email"),
      phone: gettext("Phone"),
      description: gettext("Notes")
    }
  end

  # Of a counterparty and of its third parties.
  @flags [:is_different_mail_address, :is_default]
  @counterparty_fields ~w(type full_name given_name surname display_name tax_id internal_id pesel krs regon address
                          country is_different_mail_address mail_address mail_country email phone description)a

  defp counterparty_changes(saved, changeset),
    do: field_changes(@counterparty_fields, counterparty_labels(), saved, changeset, &counterparty_value/2)

  defp counterparty_value(_field, value) when value in [nil, ""], do: nil
  defp counterparty_value(:type, type), do: buyer_type(type)
  defp counterparty_value(:is_different_mail_address, value), do: flag(value)

  defp counterparty_value(field, code) when field in [:country, :mail_country], do: CountryCodes.country_name(code)

  defp counterparty_value(_field, value), do: value

  defp field_changes(fields, labels, saved, changeset, show) do
    # A new record leaves out the flags that are off; a saved one shows both sides of a flag.
    value = fn field, value ->
      if saved && field in @flags, do: yes_no(value), else: show.(field, value)
    end

    fields
    |> Enum.map(fn field ->
      later = Ash.Changeset.get_attribute(changeset, field)

      change(
        labels[field],
        saved && value.(field, Map.fetch!(saved, field)),
        value.(field, later)
      )
    end)
    |> Enum.reject(&(&1.from == &1.to))
  end

  defp third_party(id, scope) do
    query = Ash.Query.filter(CounterpartyThirdParty, id == ^id)

    case result(Invoicing.list_counterparty_third_parties(%{}, scope: scope, query: query)) do
      {:ok, [relation]} -> {:ok, relation}
      _missing -> :error
    end
  end

  defp refuse_saved_role({:ok, references, _changes} = plan, changeset, scope) do
    {:ok, given} = Ash.Changeset.apply_attributes(changeset, force?: true)
    filter = %{buyer_id: given.buyer_id, party_id: given.party_id}

    with {:ok, relations} <-
           result(Invoicing.list_counterparty_third_parties(filter, scope: scope)) do
      if Enum.any?(relations, &(&1.id != given.id and &1.role == given.role)),
        do: {:refused, references, gettext("The counterparty already has this role on the buyer's invoices.")},
        else: plan
    end
  end

  defp refuse_saved_role(failure, _changeset, _scope), do: failure

  defp third_party_labels do
    %{
      role: gettext("Role on the invoice"),
      role_description: gettext("The role in your own words"),
      share: pgettext("third party on an invoice", "Share"),
      is_default: gettext("Suggest right under the buyer on every new invoice")
    }
  end

  # The role reads as the choice of the invoice form: only a branch of the buyer has the recipient role.
  defp third_party_changes(saved, changeset) do
    {:ok, later} = Ash.Changeset.apply_attributes(changeset, force?: true)
    labels = third_party_labels()
    role = change(labels.role, saved && third_party_role(saved), third_party_role(later))

    fields =
      field_changes(
        [:role_description, :share, :is_default],
        labels,
        saved,
        changeset,
        &third_party_value/2
      )

    if role.from == role.to, do: fields, else: [role | fields]
  end

  defp third_party_role(%{role: nil}), do: nil
  defp third_party_role(relation), do: relation |> ThirdPartyRoles.of() |> ThirdPartyRoles.label()

  defp third_party_value(_field, nil), do: nil

  defp third_party_value(:share, share), do: "#{share |> Decimal.normalize() |> Decimal.to_string(:normal)} %"

  defp third_party_value(:is_default, default?), do: flag(default?)
  defp third_party_value(_field, value), do: value

  # The values Firmowid had calculated, given by a person: saving them keeps the forecast off the payment.
  defp confirmed(%{is_automatic: true, edited_at: nil} = expected, changeset, references) do
    given =
      Enum.filter(
        [
          Ash.Changeset.get_argument(changeset, :date) &&
            change(gettext("Date"), nil, date(expected.date)),
          Ash.Changeset.get_argument(changeset, :amount) &&
            change(gettext("Amount"), nil, to_string(expected.amount))
        ],
        & &1
      )

    if given == [], do: unchanged(references), else: {:ok, references, given}
  end

  defp confirmed(_expected, _changeset, references), do: unchanged(references)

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

  # Nothing is known to be due on a draft without a currency.
  defp payment_mismatch(_kind, nil, _transfers), do: nil

  # Amounts in another currency or in the wrong direction say nothing about how much was paid.
  defp payment_mismatch(kind, due, transfers) do
    differences =
      Enum.reject(
        [
          cancelled_mismatch(transfers),
          currency_mismatch(due, transfers),
          direction_mismatch(due, transfers)
        ],
        &is_nil/1
      )

    if differences == [],
      do: amount_mismatch(kind, due, transfers),
      else: Enum.join(differences, " ")
  end

  # The payment may be linked only after the correction, as may its refund, and nothing tells them from
  # a transfer for another invoice.
  defp cancelled_mismatch(%{cancelled_unpaid?: true}) do
    gettext("The invoice was cancelled with a correction. Approve only if this is its payment or its refund.")
  end

  defp cancelled_mismatch(_transfers), do: nil

  defp currency_mismatch(due, %{proposed: proposed}) do
    other = other_currencies(proposed, due)

    if other != [] do
      gettext("The transfer is in %{transfer} and the invoice in %{invoice}.",
        transfer: Enum.join(other, ", "),
        invoice: due.currency
      )
    end
  end

  defp other_currencies(transfers, due),
    do: transfers |> Enum.map(& &1.amount.currency) |> Enum.uniq() |> List.delete(due.currency)

  # What is due on either side is positive for money that comes in and negative for money that goes out.
  defp direction_mismatch(due, %{proposed: proposed}) do
    pays? = fn direction -> Enum.any?(proposed, &(&1.direction == direction)) end

    cond do
      Money.positive?(due) and pays?.(:expense) ->
        gettext(
          "The money goes out of the account, but this invoice waits for an incoming payment. Approve only if it is a refund."
        )

      Money.negative?(due) and pays?.(:income) ->
        gettext("The money comes into the account, but this invoice waits to be paid. Approve only if it is a refund.")

      true ->
        nil
    end
  end

  # What an invoice still waits for stands on the card. Nothing there tells of a cost transfer above it.
  defp amount_mismatch(:sales, _due, _transfers), do: nil

  # Transfers in several currencies do not add up.
  defp amount_mismatch(:cost, due, %{linked: linked} = transfers) do
    if other_currencies(linked, due) == [], do: sum_mismatch(due, transfers)
  end

  defp sum_mismatch(due, %{linked: linked, shared?: shared?}) do
    paid = linked |> Enum.map(& &1.signed_amount) |> Enum.reduce(&Money.add!/2) |> Money.abs()
    refund? = Money.positive?(due)
    due = Money.abs(due)

    # One transfer for several invoices is normal, and then it is more than each of them. A part of a
    # refund settles it whole.
    unexplained? =
      case Money.compare!(paid, due) do
        :eq -> false
        :lt -> refund?
        :gt -> not shared?
      end

    if unexplained? and not Money.zero?(due) do
      gettext(
        "The linked transfers add up to %{paid} and the invoice is for %{due}. Once approved, the invoice counts as paid.",
        paid: Money.to_string!(paid),
        due: Money.to_string!(due)
      )
    end
  end

  # An earlier transfer counts with what it paid of this cost, or whole when that is not known or is
  # nothing: a prepayment or an overpayment.
  defp own_parts(transfers, %CostInvoice{transactions_join_assoc: links}) do
    parts = Map.new(links, &{&1.transaction_id, &1.amount})

    for transfer <- transfers do
      part = parts[transfer.id]

      if part && Money.positive?(part),
        do: %{transfer | signed_amount: Money.negate!(part)},
        else: transfer
    end
  end

  defp own_parts(transfers, _sale), do: transfers

  defp pays_another?(transfer, invoice_id, card) do
    linked = Enum.map(transfer.sales_invoices ++ transfer.cost_invoices, &{&1.id, transfer.id})

    Enum.any?((linked -- card.unlinks) ++ card.links, fn {id, transaction_id} ->
      id != invoice_id and transaction_id == transfer.id
    end)
  end

  # The invoice of a pair to refuse, named by its id alone: a cost, or else a sale.
  defp read_invoice(id, scope) do
    case read(:cost, id, scope, PaymentMatchRefusal.loads(:cost)) do
      {:ok, invoice} ->
        {:ok, :cost, invoice}

      :error ->
        with {:ok, invoice} <- read(:sales, id, scope, PaymentMatchRefusal.loads(:sales)),
             do: {:ok, :sales, invoice}
    end
  end

  defp already_refused,
    do: gettext("This pair is already marked as not matching, so nothing would change. Reject this proposal.")

  defp not_refused, do: gettext("This pair is not marked as not matching, so nothing would change. Reject this proposal.")

  # An undone link keeps the pair apart whatever the tool removes.
  defp kept_refusal(refusals, invoice, transaction) do
    if Refusals.undone?(refusals, invoice, transaction),
      do:
        gettext_noop(
          "Firmowid will not propose this pair again, because the transfer was unlinked from the invoice. You can still link them yourself."
        )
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
        failure -> {:halt, failure}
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

  # What the transfer's page names of a trip. Its own row always shows, because one person's trips to
  # the same client may differ only in their dates.
  defp trip_changes(before, later) do
    details = [
      change(gettext("Employee"), before[:employee], later[:employee]),
      "business trips table"
      |> pgettext("Dates")
      |> change(before[:dates], later[:dates])
      |> Map.put(:nowrap?, true),
      change(pgettext("business trip transfer", "Pays for"), before[:part], later[:part])
    ]

    [
      change(pgettext("business trips table", "Business trip"), before[:title], later[:title])
      | Enum.reject(details, &(&1.from == &1.to))
    ]
  end

  defp expected_change(_before, %{expected: nil}, _transaction), do: nil

  defp expected_change(before, %{expected: expected}, %{amount: amount}) do
    difference =
      if Money.to_currency_code(amount) == Money.to_currency_code(expected),
        do: Money.abs(Money.sub!(Money.abs(amount), expected))

    later =
      if difference && Money.positive?(difference) do
        "#{expected} · #{gettext("Difference from transfer: %{amount}", amount: to_string(difference))}"
      else
        to_string(expected)
      end

    earlier = before && before.expected && to_string(before.expected)
    change(pgettext("business trip transfer", "Amount from the business trip"), earlier, later)
  end

  # A well-formed id of a trip the user cannot read is refused with the assignment's own reason; the
  # card has nothing of the trip to show.
  defp chosen_trip(transaction, id, payment, scope) do
    with :error <- business_trip(id, payment, scope),
         {:ok, id} <- Ecto.UUID.cast(id),
         reason when is_binary(reason) <-
           ConnectDelegation.conflict(transaction.id, id, payment, scope) do
      {:refused, [{:transaction, transaction.id}], Gettext.gettext(Firmowid.Gettext, reason)}
    else
      {:ok, trip} -> {:ok, trip}
      _malformed -> :error
    end
  end

  defp business_trip(%{delegation_id: nil}, _scope), do: {:ok, nil}

  defp business_trip(%{delegation_id: id, delegation_payment: payment}, scope), do: business_trip(id, payment, scope)

  defp business_trip(id, payment, scope) when is_binary(id) do
    with {:ok, trip} <-
           result(
             Delegations.get_delegation(id,
               scope: scope,
               load: [:expenses, member: :display_name]
             )
           ) do
      expected = Enum.find(Settlement.payments(trip), &(&1.kind == payment))

      {:ok,
       %{
         id: trip.id,
         payment: payment,
         title: trip.title,
         employee: trip.member.display_name,
         dates: DelegationPresentation.format_range(trip.start_date, trip.end_date),
         part: delegation_payment(payment),
         expected: expected && expected.amount
       }}
    end
  end

  defp business_trip(_id, _payment, _scope), do: :error

  defp delegation_payment(:advance), do: gettext("Advance")
  defp delegation_payment(:settlement), do: pgettext("business trip transfer", "Settlement")

  defp tags([]), do: nil

  defp tags(tags) do
    percentages = CategoryTotals.percentages(tags)

    Enum.map_join(tags, ", ", fn
      %{kind: :project, tag_definition: %{id: id, name: name}} when is_map_key(percentages, id) ->
        "#{name} #{Amounts.percent_label(percentages[id])}"

      %{kind: :project, tag_definition: %{name: name}} ->
        name

      %{kind: kind} ->
        category_label(kind)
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

  defp hour(datetime), do: Calendar.strftime(local(datetime), "%H:%M")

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
      {gettext("Advance invoice"), &flag(&1.ksef_invoice_kind == :advance, saved)},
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
      {gettext("Tax ID other than an EU VAT number"), &flag(&1.buyer_other_tax_id, saved)},
      {gettext("Correspondence address"), & &1.buyer_mail_address},
      {gettext("Correspondence country"), & &1.buyer_mail_country},
      {gettext("Different correspondence address"), &flag(&1.buyer_is_different_mail_address, saved)},
      {gettext("Email"), & &1.buyer_email},
      {gettext("Phone"), & &1.buyer_phone},
      {gettext("Description"), & &1.buyer_description},
      {gettext("Issue date"), &(&1.issue_date && date(&1.issue_date))},
      {if(advance?, do: gettext("Payment date"), else: gettext("Sale date")), &(&1.sale_date && date(&1.sale_date))},
      not paid? && {gettext("Due date"), &(&1.due_date && date(&1.due_date))},
      {gettext("Payment date"), &(&1.paid_on && date(&1.paid_on))},
      {gettext("Payment method"), &payment_method(&1.payment_method)},
      {gettext("Bank account number"), & &1.seller_account_number},
      {gettext("Cash accounting"), &flag(&1.is_cash_account, saved)},
      {gettext("Reverse charge"), &flag(&1.is_reverse_charge, saved)},
      {gettext("VAT exemption"), &(&1.vat_exemption_type && VatExemption.label(&1.vat_exemption_type))},
      {gettext("Exemption basis"), & &1.vat_exemption_basis},
      {gettext("Invoice note"), & &1.invoice_note},
      {gettext("Third parties"), &third_parties(&1.third_parties)},
      {gettext("Internal note"), & &1.internal_note},
      {gettext("Email the invoice to the counterparty once it is issued"), &flag(&1.should_send_emails, saved)}
    ]
    |> Enum.filter(& &1)
    |> Enum.map(fn {label, value} ->
      {label, saved && blank(value.(saved)), blank(value.(revised))}
    end)
    |> Enum.reject(fn {_label, before, later} -> before == later end)
    |> Enum.map(fn {label, before, later} -> change(label, before, later) end)
    |> Kernel.++(item_changes(saved, revised))
  end

  # They change what the buyer pays, and here come from the copied invoice, not from the user.
  defp settlement_changes(entries), do: Enum.map(entries, &settlement_change(&1, :to))

  defp settlement_change(%{kind: kind, amount: amount, reason: reason}, side) do
    label =
      if kind == :charge,
        do: pgettext("sales invoice settlement", "Charges"),
        else: pgettext("sales invoice settlement", "Deductions")

    text = "#{reason} · #{amount |> Decimal.normalize() |> Decimal.to_string(:normal)}"
    if side == :from, do: change(label, text, nil), else: change(label, nil, text)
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

  defp item_changes(nil, revised) do
    [
      change(gettext("Items"), nil, items(revised)),
      change(gettext("VAT"), nil, vat_rates(revised))
    ]
  end

  # A revised invoice shows only the lines that differ, unless that could hide a difference.
  defp item_changes(saved, revised) do
    [saved, revised] = Enum.map([saved, revised], &in_stored_order/1)
    diff = not same_items?(saved, revised) && item_diff(saved, revised)

    cond do
      same_items?(saved, revised) ->
        []

      diff ->
        [Map.put(diff, :label, gettext("Items"))]

      true ->
        Enum.filter(
          [
            change(gettext("Items"), items(saved), items(revised)),
            vat_rates(saved) != vat_rates(revised) &&
              change(gettext("VAT"), vat_rates(saved), vat_rates(revised))
          ],
          & &1
        )
    end
  end

  defp in_stored_order(invoice) do
    %{
      invoice
      | sales_invoice_items: Enum.sort_by(invoice.sales_invoice_items, & &1.index)
    }
  end

  # A revision replaces the lines, so nothing but their content says which is which. They are
  # paired by name, a renamed one by its position when all else is equal, and only where that is
  # certain: one line per name, the kept lines in their order, new lines at the end, nothing both
  # added and removed. Otherwise, or when the lines differ in what has no label here (the
  # currency, the amounts a document states), the card shows both lists whole.
  defp item_diff(saved, revised) do
    before = saved.sales_invoice_items
    later = revised.sales_invoice_items

    with true <- saved.currency == revised.currency,
         true <- distinct?(before) and distinct?(later),
         {pairs, removed, added} = pair_items(before, later),
         true <- removed == [] or added == [],
         true <- order_kept?(pairs),
         true <- appended?(added, length(later)),
         true <- Enum.all?(pairs, fn {{old, _}, {new, _}} -> stated(old) == stated(new) end),
         compared =
           Enum.map(pairs, fn {{old, _}, {new, _}} -> {old, new, differing(old, new)} end),
         changed =
           for(
             {old, new, [_ | _] = differing} <- compared,
             do: changed_line(old, new, differing, saved.currency)
           ),
         [_ | _] = entries <-
           changed ++ whole_lines(:added, added, revised) ++ whole_lines(:removed, removed, saved) do
      unchanged = for {_old, new, []} <- compared, do: full_line(new, revised.currency)

      %{items: entries, unchanged: unchanged}
    else
      _unsure -> nil
    end
  end

  defp distinct?(items) do
    indexes = items |> Enum.map(& &1.index) |> Enum.reject(&is_nil/1)

    indexes == Enum.uniq(indexes) and length(Enum.uniq_by(items, & &1.name)) == length(items)
  end

  # The pairs as `{{old, position}, {new, position}}`, then what is left of each list.
  defp pair_items(before, later) do
    before = Enum.with_index(before)
    later = Enum.with_index(later)
    by_name = Map.new(later, fn {item, position} -> {item.name, {item, position}} end)

    named = for {item, _} = old <- before, new = by_name[item.name], do: {old, new}
    {old_named, new_named} = Enum.unzip(named)

    renamed =
      for {item, position} = old <- before -- old_named,
          {other, ^position} = new <- later -- new_named,
          Keyword.delete(field_values(item), :name) == Keyword.delete(field_values(other), :name),
          do: {old, new}

    pairs = Enum.sort_by(named ++ renamed, fn {{_, position}, _} -> position end)
    {paired_old, paired_new} = Enum.unzip(pairs)

    {pairs, before -- paired_old, later -- paired_new}
  end

  defp order_kept?(pairs) do
    positions = Enum.map(pairs, fn {_old, {_item, position}} -> position end)
    positions == Enum.sort(positions)
  end

  # A line put between kept ones would not say where, so only lines at the end count as added.
  defp appended?(added, count) do
    Enum.map(added, &elem(&1, 1)) == Enum.to_list((count - length(added))..(count - 1)//1)
  end

  defp stated(item) do
    Enum.map(
      [:stated_net_value, :stated_vat_value, :stated_gross_value],
      &normalize(Map.get(item, &1))
    )
  end

  # Every field of a line a user can change, as compared.
  defp field_values(item) do
    [
      name: item.name,
      quantity: normalize(item.quantity),
      unit: item.unit,
      unit_price: normalize(item.unit_price),
      discount: normalize(item.discount || Decimal.new(0)),
      vat_rate: item.vat_rate,
      gtu: item.gtu,
      annex_15: item.annex_15 == true
    ]
  end

  defp differing(old, new) do
    for {{field, before}, {field, later}} <- Enum.zip(field_values(old), field_values(new)),
        before != later,
        do: field
  end

  defp changed_line(old, new, differing, currency) do
    before = field_values(old)
    later = field_values(new)

    fields =
      for field <- differing do
        change(
          field_label(field),
          field_text(field, before[field], currency),
          field_text(field, later[field], currency)
        )
      end

    %{kind: :changed, name: old.name, details: details(new, differing, currency), fields: fields}
  end

  # What a changed line keeps, as it will be: the parts of today's line that did not change.
  defp details(item, differing, currency) do
    [
      amount_parts(item, differing, currency),
      :discount not in differing && discount_part(item, currency),
      :gtu not in differing && item.gtu,
      :annex_15 not in differing && item.annex_15 && gettext("annex 15"),
      :vat_rate not in differing && vat_part(item)
    ]
    |> List.flatten()
    |> joined()
  end

  # "Quantity unit × price" reads only whole, so with one of the three changed the other two are
  # named one by one.
  defp amount_parts(item, differing, currency) do
    quantity? = :quantity not in differing
    unit? = :unit not in differing
    price? = :unit_price not in differing

    if quantity? and unit? and price? do
      gettext("%{quantity} %{unit} × %{price} net",
        quantity: item.quantity,
        unit: item.unit,
        price: price_text(item.unit_price, currency)
      )
    else
      quantity = if unit?, do: "#{item.quantity} #{item.unit}", else: to_string(item.quantity)

      [
        quantity? && labelled(:quantity, quantity),
        not quantity? && unit? && labelled(:unit, item.unit),
        price? && labelled(:unit_price, price_text(item.unit_price, currency))
      ]
    end
  end

  defp labelled(field, text), do: "#{field_label(field)}: #{text}"

  defp field_label(:name), do: gettext("Name")
  defp field_label(:quantity), do: gettext("Quantity")
  defp field_label(:unit), do: pgettext("sales invoice items", "Unit")
  defp field_label(:unit_price), do: gettext("Net price")
  defp field_label(:discount), do: gettext("Discount")
  defp field_label(:vat_rate), do: gettext("VAT rate")
  defp field_label(:gtu), do: gettext("GTU")
  defp field_label(:annex_15), do: gettext("Annex 15")

  defp field_text(:quantity, quantity, _currency), do: Decimal.to_string(quantity, :normal)
  defp field_text(:unit_price, price, currency), do: price_text(price, currency)

  defp field_text(:discount, discount, currency) do
    if not Decimal.eq?(discount, 0), do: price_text(discount, currency)
  end

  defp field_text(:vat_rate, rate, _currency), do: rate && VatRate.label(rate)
  defp field_text(:annex_15, marked?, _currency), do: yes_no(marked?)
  defp field_text(_field, value, _currency), do: blank(value)

  # A price that formatting would round (to whole yen or forints) keeps its digits, so the
  # card shows the price that is saved and two close prices differ.
  defp price_text(price, currency) do
    money = Money.new(currency, price)

    if Money.equal?(Money.round(money, currency_digits: :accounting), money),
      do: Money.to_string!(money),
      else: Money.to_string!(money, fractional_digits: Decimal.scale(Decimal.normalize(price)))
  end

  defp whole_lines(kind, items, invoice) do
    for {item, _position} <- items, do: %{kind: kind, line: full_line(item, invoice.currency)}
  end

  # A line with all it holds, its VAT rate too: no VAT row stands beside it.
  defp full_line(item, currency), do: joined([item_line(item, currency), vat_part(item)])

  defp vat_part(item), do: item.vat_rate && gettext("VAT %{rate}", rate: VatRate.label(item.vat_rate))

  defp discount_part(item, currency) do
    item.discount && not Decimal.eq?(item.discount, 0) &&
      gettext("discount %{amount}", amount: price_text(item.discount, currency))
  end

  defp joined(parts) do
    case Enum.filter(parts, & &1) do
      [] -> nil
      parts -> Enum.join(parts, " · ")
    end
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

  # A new invoice leaves out the flags that are off; a saved one shows both sides of a flag.
  defp flag(value, nil), do: flag(value)
  defp flag(value, _saved), do: yes_no(value)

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

  defp items(invoice), do: Enum.map_join(invoice.sales_invoice_items, "; ", &item_line(&1, invoice.currency))

  defp item_line(item, currency) do
    line =
      gettext("%{name} · %{quantity} %{unit} × %{price} net",
        name: item.name,
        quantity: item.quantity,
        unit: item.unit,
        price: price_text(item.unit_price, currency)
      )

    # The goods and services group is a KSeF code (GTU_01 to GTU_13), shown as it is sent.
    joined([line, discount_part(item, currency), item.gtu, item.annex_15 && gettext("annex 15")])
  end
end
