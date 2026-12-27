defmodule Firmowid.Core.Notifiers.InboxChanged do
  @moduledoc """
  Tells the organization's open pages that something the inbox shows changed: the team's requests,
  trips, contracts and salaries, invoices, pro formas, invoice forecasts, transfers, expected payments, Stripe payments
  and refunds, the bank, KSeF and Stripe connections, the company's own settings, tax settings, its
  decision on new terms, counterparties, a cost invoice file that could not be read, a work session, where a member works today or an item the
  company put aside.

  Resources list it in `simple_notifiers`; the kind of change follows from the
  resource. Subscribers get `{:inbox_changed, kind, node}` after the change commits and reload
  what they show; the message carries no data, so it never leaks a record to
  members who may not see it.

  `changed_since?/2` tells whether what was built from the company's records is out of date.
  """

  use Ash.Notifier

  alias Ash.Notifier.Notification
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core.Organization

  @type kind :: :company | :presence

  @company [
    Blob,
    Firmowid.Core.InboxSnooze,
    Firmowid.Core.Member,
    Organization,
    Firmowid.Core.TermsDecision,
    Firmowid.Delegations.Delegation,
    Firmowid.Finances.BankAccount,
    Firmowid.Finances.ExpectedTransaction,
    Firmowid.Finances.Requisition,
    Firmowid.Finances.Transaction,
    Firmowid.Invoicing.CostInvoice,
    Firmowid.Invoicing.Counterparty,
    Firmowid.Invoicing.ExpectedInvoice,
    Firmowid.Invoicing.ProFormaInvoice,
    Firmowid.Invoicing.RecurringInvoice,
    Firmowid.Invoicing.SalesInvoice,
    Firmowid.Invoicing.SkippedKsefSalesInvoice,
    Firmowid.Invoicing.StripeConnection,
    Firmowid.Invoicing.StripePayment,
    Firmowid.Invoicing.StripeRefund,
    Firmowid.Ksef.Credential,
    Firmowid.Payroll.UserEmploymentContract,
    Firmowid.Payroll.UserSalary,
    Firmowid.Taxes.TaxYear,
    Firmowid.Timetracker.HoursRecord,
    Firmowid.Timetracker.LeaveRequest
  ]
  # The changes of a file that bring it into the inbox or take it out; its other ones happen on
  # every upload and read, whose invoice announces itself.
  @file_changes [
    :mark_processing_failed,
    :mark_processing_pending,
    :read_again,
    :discard_unread_cost_file,
    :cleanup_failed_document_blob
  ]
  @presence [Firmowid.Timetracker.Session, Firmowid.Timetracker.DayWorkplace]

  @kinds Map.new(Enum.map(@company, &{&1, :company}) ++ Enum.map(@presence, &{&1, :presence}))

  @cache :inbox

  # Longer than anything built from the records is kept.
  @remembered_ms to_timeout(hour: 1)

  @doc "Subscribes the calling process to inbox changes of one organization."
  @spec subscribe(Ash.UUID.t()) :: :ok | {:error, term()}
  def subscribe(organization_id), do: Phoenix.PubSub.subscribe(Firmowid.PubSub, topic(organization_id))

  @doc false
  @impl true
  @spec notify(Notification.t()) :: :ok
  def notify(%Notification{resource: Organization = resource, data: %{id: id}}), do: announce(resource, id)

  def notify(%Notification{resource: Blob, action: %{name: name}, data: data})
      when name not in @file_changes or data.processing_target != :cost_invoice, do: :ok

  def notify(%Notification{resource: resource, data: %{organization_id: organization_id}})
      when is_binary(organization_id) and is_map_key(@kinds, resource), do: announce(resource, organization_id)

  def notify(_notification), do: :ok

  defp announce(resource, organization_id) do
    kind = Map.fetch!(@kinds, resource)
    if kind == :company, do: remember(organization_id)

    Phoenix.PubSub.broadcast(
      Firmowid.PubSub,
      topic(organization_id),
      {:inbox_changed, kind, node()}
    )

    :ok
  end

  @doc """
  Records on this node that the company's records just changed. Changes made on this node are
  recorded before their message goes out; a subscriber records those of other nodes.
  """
  @spec remember(Ash.UUID.t()) :: :ok
  def remember(organization_id) do
    Cachex.put(@cache, {:changed_at, organization_id}, System.monotonic_time(), expire: @remembered_ms)

    :ok
  end

  @doc "Whether the company's records changed at or after `moment`, a `System.monotonic_time/0`."
  @spec changed_since?(Ash.UUID.t(), integer()) :: boolean()
  def changed_since?(organization_id, moment) do
    case Cachex.get(@cache, {:changed_at, organization_id}) do
      {:ok, nil} -> false
      {:ok, changed_at} -> changed_at >= moment
    end
  end

  defp topic(organization_id), do: "inbox:#{organization_id}"
end
