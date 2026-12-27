defmodule Firmowid.Invoicing.ExpectedInvoice do
  @moduledoc """
  A sales invoice the company expects to issue on a given day, such as a stage of a signed contract.

  It is not an invoice: it has no number, never goes to KSeF and counts towards neither sales nor
  taxes, so it is a resource of its own rather than a kind of `Firmowid.Invoicing.SalesInvoice`: no
  reader of sales has to leave it out. Each one is independent, with its own date, lines and amount.

  When its day comes it becomes an ordinary invoice, once. It names no seller, as the invoice takes
  the company's details of the day it is issued, and keeps a payment term in days rather than a due
  date, which counts from that day too.

  ## Actions

    * `:list` — expected invoices by planned date, optionally only the open ones
    * `:create` / `:update` — save data an invoice could be issued with, validated as one
    * `:create_occurrence` / `:follow_cycle` — one of a recurring invoice, with the data of its cycle
    * `:skip` / `:unskip` — this one will not be issued, or will be after all
    * `:link_invoice` — remember the invoice made from it; one expected invoice gets one invoice
    * `:create_invoice_draft` — save that invoice as a draft and link it. In the browser
      `Firmowid.Invoicing.WizardState` makes the invoice, see its `:create_from_expected_invoice`
    * `:issue` — issue it in one step, as the inbox does
    * `:destroy` — delete it; an invoice made from it stays
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged],
    fragments: [Firmowid.Invoicing.PlannedInvoice]

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.PlanIncludes
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.Actions
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Types.ExpectedInvoiceInput
  alias Firmowid.Resource

  require Resource

  # What it shares with an invoice, under the same names.
  @document_fields [
    :invoice_type,
    :payment_method,
    :currency,
    :is_reverse_charge,
    :is_cash_account,
    :vat_exemption_type,
    :vat_exemption_basis,
    :invoice_note,
    :internal_note,
    :counterparty_id,
    :seller_account_number,
    :buyer_type,
    :buyer_id,
    :buyer_full_name,
    :buyer_given_name,
    :buyer_surname,
    :buyer_pesel,
    :buyer_display_name,
    :buyer_address,
    :buyer_country,
    :buyer_address_country,
    :buyer_other_tax_id,
    :buyer_email,
    :buyer_phone,
    :buyer_description
  ]

  @doc "The fields it shares with `Firmowid.Invoicing.SalesInvoice`, under the same names."
  @spec document_fields() :: [atom()]
  def document_fields, do: @document_fields

  postgres do
    table "expected_invoices"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :counterparty, on_delete: :nilify
      reference :sales_invoice, on_delete: :nilify
      reference :recurring_invoice, on_delete: :delete
    end

    custom_indexes do
      index [:organization_id, :issue_date]
      index [:counterparty_id]
      index [:sales_invoice_id]
    end
  end

  actions do
    defaults [:read]

    destroy :destroy do
      description "Delete one added on its own. An occurrence of a cycle is skipped instead, as the cycle would add it again."
      primary? true
      require_atomic? false

      validate absent(:recurring_invoice_id),
        message: gettext_noop("This invoice belongs to a cycle. Skip it instead.")
    end

    destroy :remove_occurrence do
      description "Delete an occurrence its cycle no longer has."
      validate present(:recurring_invoice_id)
    end

    read :list do
      description "List expected invoices by their planned issue date, the earliest first."
      argument :date_from, :date, description: "Inclusive start of the planned issue date range."
      argument :date_to, :date, description: "Inclusive end of the planned issue date range."

      argument :open, :boolean,
        description: "true for those still to be issued, false for those skipped or already invoiced."

      filter expr(is_nil(^arg(:date_from)) or issue_date >= ^arg(:date_from))
      filter expr(is_nil(^arg(:date_to)) or issue_date <= ^arg(:date_to))
      filter expr(is_nil(^arg(:open)) or is_open == ^arg(:open))

      prepare build(sort: [issue_date: :asc, id: :asc])
      pagination offset?: true, countable: true, required?: false, default_limit: 50
    end

    create :create do
      description "Save an invoice expected to be issued on a later day. Its data is validated as an invoice."
      primary? true
      accept []
      argument :expected_invoice, ExpectedInvoiceInput, allow_nil?: false

      change __MODULE__.Changes.ApplyInput
    end

    create :create_occurrence do
      description "Add an occurrence of a recurring invoice, with the cycle's data."
      accept [:recurring_invoice_id, :period, :sales_invoice_id, :issued_automatically]
      validate present([:recurring_invoice_id, :period])
      change __MODULE__.Changes.FollowCycle
    end

    update :follow_cycle do
      description "Take the data from the cycle again, dropping a person's changes."
      require_atomic? false
      accept []
      validate present(:recurring_invoice_id)
      change get_and_lock_for_update()
      change __MODULE__.Changes.RequireOpen
      change __MODULE__.Changes.FollowCycle
    end

    update :update do
      description "Change an expected invoice that is still to be issued; a null field stays as it is."
      primary? true
      require_atomic? false
      accept []
      argument :expected_invoice, ExpectedInvoiceInput, allow_nil?: false
      argument :cleared, {:array, :atom}, default: [], public?: false

      change get_and_lock_for_update()
      change __MODULE__.Changes.RequireOpen
      change __MODULE__.Changes.ApplyInput

      # The corrected data can be issued automatically again.
      change set_attribute(:issue_failure, nil)

      # From now on a change of the cycle leaves it alone.
      change set_attribute(:edited_at, &DateTime.utc_now/0),
        where: [present(:recurring_invoice_id)]
    end

    update :skip do
      description "Mark that this invoice will not be issued."
      require_atomic? false
      accept []

      change get_and_lock_for_update()
      change __MODULE__.Changes.RequireOpen
      change set_attribute(:skipped_at, &DateTime.utc_now/0)
    end

    update :unskip do
      description "Expect a skipped invoice again."
      accept []
      change set_attribute(:skipped_at, nil)
    end

    update :link_invoice do
      description "Remember the invoice made from it. Fails when it already has one or was skipped."
      require_atomic? false
      accept [:sales_invoice_id, :issued_automatically]

      # On the locked row, so two open wizards cannot make two invoices.
      change get_and_lock_for_update()
      change {__MODULE__.Changes.RequireOpen, running_cycle?: true}
      change set_attribute(:issue_failure, nil)
    end

    update :record_issue_failure do
      description "Remember why Firmowid could not issue it by itself; a person takes over."
      require_atomic? false
      accept [:issue_failure]

      change get_and_lock_for_update()
      change __MODULE__.Changes.RequireOpen
    end

    action :create_invoice_draft, :struct do
      description "Save an expected invoice as a draft of a VAT invoice and link the two."
      constraints instance_of: SalesInvoice

      argument :expected_invoice_id, :uuid_v7,
        allow_nil?: false,
        description: "ID of the expected invoice, from list_expected_invoices."

      run Actions.InvoiceFromExpected
    end

    action :issue, :struct do
      description "Issue an expected invoice today, with the next number, send it to KSeF and link the two."
      constraints instance_of: SalesInvoice
      argument :expected_invoice_id, :uuid_v7, allow_nil?: false

      argument :seen_updated_at, :utc_datetime_usec,
        description: "The `updated_at` of the forecast the person saw; one changed since is not issued."

      run {Actions.InvoiceFromExpected, issue?: true}
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:recurring_invoicer]},
      action([:read, :list, :create_occurrence, :issue, :link_invoice, :record_issue_failure])
    ] do
      authorize_if always()
    end

    policy IsSystemActor do
      forbid_if always()
    end

    policy action_type(:read) do
      # Refused, not filtered to nothing, so `Ash.can?/2` tells who may open the pages.
      access_type :strict
      authorize_if {AtLeastRole, role: :invoicing}
      authorize_if {ActorRole, role: :sales_invoicing}
    end

    # Only adding: after a move to a lower plan the saved ones can still be changed and issued.
    policy action_type(:create) do
      authorize_if {PlanIncludes, feature: :expected_invoices}
    end

    policy action_type([:create, :update, :destroy, :action]) do
      authorize_if {AtLeastRole, role: :accountant}
      authorize_if {ActorRole, role: :sales_invoicing}
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "expected_invoice"

    publish_all :create, ["created", :_tenant]
    publish_all :update, ["updated", :_tenant]
    publish_all :destroy, ["destroyed", :_tenant]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :skipped_at, :utc_datetime do
      public? true
      description "When a person decided it will not be issued; null otherwise."
    end

    attribute :period, :date do
      public? true

      description "The first day of the month this occurrence of a recurring invoice is for; null for a single one."
    end

    # See `Firmowid.Invoicing.ExpectedInvoice.IssueFailure`.
    attribute :issue_failure, {:array, :map} do
      description "Why it could not be issued automatically; null otherwise."
    end

    attribute :issued_automatically, :boolean do
      description "Whether Firmowid or a person made its invoice; null when it never had one. Stays when the draft is deleted."
    end

    attribute :edited_at, :utc_datetime do
      public? true

      description "When a person changed this occurrence, which the cycle no longer changes; null otherwise."
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    # The cycle it is an occurrence of; nil for one added on its own.
    belongs_to :recurring_invoice, RecurringInvoice, allow_nil?: true, public?: true

    # The invoice made from it. Deleting its draft clears the link, so another can be made.
    belongs_to :sales_invoice, SalesInvoice, allow_nil?: true, public?: true
  end

  calculations do
    calculate :is_open,
              :boolean,
              expr(
                is_nil(skipped_at) and is_nil(sales_invoice_id) and
                  is_nil(recurring_invoice.paused_on)
              ) do
      public? true

      description "Whether it is still to be issued: not skipped, made into an invoice or paused with its cycle."
    end
  end

  identities do
    identity :unique_occurrence, [:recurring_invoice_id, :period]
  end

  @doc "Why nothing can be done with one that is no longer open, in English for Gettext, or nil."
  @spec closed_message(t()) :: String.t() | nil
  def closed_message(%{sales_invoice_id: id}) when not is_nil(id),
    do: gettext_noop("An invoice was already created from this forecast.")

  def closed_message(%{skipped_at: at}) when not is_nil(at), do: gettext_noop("This forecast was skipped.")

  def closed_message(_open), do: nil

  @doc "Why no invoice can be made from one now, as `closed_message/1`. Needs its `recurring_invoice` loaded."
  @spec unissuable_message(t()) :: String.t() | nil
  def unissuable_message(%{recurring_invoice: %{paused_on: %Date{}}} = expected) do
    closed_message(expected) ||
      gettext_noop("The cycle is paused, so this forecast is not on the invoice list. Resume the cycle to issue it.")
  end

  def unissuable_message(expected), do: closed_message(expected)
end
