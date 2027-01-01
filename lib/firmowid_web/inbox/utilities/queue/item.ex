defmodule FirmowidWeb.Inbox.Utilities.Queue.Item do
  @moduledoc """
  One thing to settle in the inbox, and the section its deadline puts it in.

  An item's id names its record and the stage or period of its problem, as the
  company puts items aside by id (`Firmowid.Core.InboxSnooze`): putting one stage
  aside must not hide the next one, such as a trip's settlement after its order.
  """

  alias Firmowid.Invoicing.SellerAccount
  alias FirmowidWeb.Settings.Utilities.TaxSettings

  @type section :: :fix | :today | :soon | :month | :earlier | :info
  @type category :: :sales | :transactions | :payments | :team | :settings
  @type decision :: %{
          required(:action) => atom(),
          required(:record_id) => String.t(),
          required(:label) => String.t(),
          required(:primary?) => boolean(),
          optional(:row_label) => String.t(),
          optional(:confirm) => String.t(),
          optional(:seen_updated_at) => DateTime.t()
        }
  @type fact :: %{
          required(:label) => String.t(),
          required(:value) => String.t(),
          optional(:copy) => String.t(),
          optional(:bank) => struct()
        }
  @typedoc "An invoice; with `refund?` the seller of a cost invoice gives its `total` back."
  @type invoice :: %{
          optional(:refund?) => boolean(),
          number: String.t(),
          issued_on: Date.t() | nil,
          side: :sales | :cost,
          party: String.t() | nil,
          total: String.t(),
          due_on: Date.t() | nil,
          href: String.t(),
          lines: [String.t()],
          matching: [:number | :party | :total]
        }
  @typedoc "The pair a confirmation connects (`Firmowid.Invoicing.PaymentProposals`)."
  @type match :: %{
          invoice_id: String.t(),
          invoice_amount: Money.t(),
          transaction_id: String.t(),
          transfer_amount: Money.t(),
          transfer_party: String.t() | nil,
          transfer_title: String.t() | nil,
          booked_on: Date.t()
        }
  @typedoc "A regular invoice: those already issued and the forecasts a cycle would add."
  @type series :: %{
          issued: [%{date: String.t(), number: String.t(), amount: String.t()}],
          planned: [%{date: String.t(), amount: String.t()}]
        }
  @typedoc "A `permanent?` item cannot be put aside; one that `returns?` only until a day, not for good."
  @type t :: %{
          optional(:decisions) => [decision()],
          optional(:date_range) => String.t(),
          optional(:period) => {Date.t(), Date.t()},
          optional(:due_on) => Date.t() | nil,
          optional(:paid_on) => Date.t(),
          optional(:paid_transfer) => %{id: String.t(), amount: Money.t()},
          optional(:amount) => String.t(),
          optional(:income?) => boolean(),
          optional(:side) => :sales | :cost,
          optional(:bank) => struct(),
          optional(:facts) => [fact()],
          optional(:invoice) => invoice(),
          optional(:match) => match(),
          optional(:series) => series(),
          optional(:note) => String.t() | nil,
          optional(:account_warning) => %{change: SellerAccount.change(), read_from_document?: boolean()} | nil,
          optional(:invoice_for) => transaction_id :: String.t(),
          optional(:not_this) => String.t(),
          optional(:permanent?) => boolean(),
          optional(:returns?) => boolean(),
          optional(:page) => %{label: String.t(), href: String.t()},
          optional(:differences) => [TaxSettings.difference()],
          optional(:action) => String.t(),
          optional(:row_label) => String.t(),
          optional(:href) => String.t(),
          optional(:reminder) => String.t(),
          optional(:terms_amendment) => [:accepted | :rejected],
          optional(:overdue_cost) => %{id: String.t(), arrived_late?: boolean(), changed_on: Date.t()} | nil,
          optional(:better_file_for) => String.t(),
          id: String.t(),
          section: section(),
          category: category(),
          icon: String.t(),
          title: String.t(),
          context: String.t() | nil,
          person: String.t() | nil
        }

  @soon_days 7

  @doc "How many days ahead of its deadline an item comes into the inbox."
  @spec soon_days() :: pos_integer()
  def soon_days, do: @soon_days

  @doc "The section of an item due on the given day."
  @spec section_by_due(Date.t(), Date.t()) :: section()
  def section_by_due(due_on, today) do
    case Date.diff(due_on, today) do
      days when days <= 0 -> :today
      days when days <= @soon_days -> :soon
      _later -> :month
    end
  end

  @doc "The first day of the month being closed: for its first ten days a month still closes the previous one."
  @spec closing_month(Date.t()) :: Date.t()
  def closing_month(today),
    do: today |> then(&if(&1.day <= 10, do: Date.shift(&1, month: -1), else: &1)) |> Date.beginning_of_month()
end
