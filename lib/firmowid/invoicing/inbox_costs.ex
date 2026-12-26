defmodule Firmowid.Invoicing.InboxCosts do
  @moduledoc """
  The overdue costs waiting in the company's inbox, as the assistant or an AI client connected over
  MCP goes through them with the user: which they are, skipping them as settled outside Firmowid and
  restoring them. It is the skipping of the invoice's own page (`:skip_for_matching`), done for many invoices at once.

  The costs come from the inbox itself, so the conversation is about the ones the user sees. A cost
  with a transfer that fits it is not among them: the inbox asks to confirm that transfer instead.
  """

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Books

  require Ash.Query

  @type state :: :waiting | :skipped

  # Firmowid itself skips old invoices of a KSeF import, at times hundreds, and the user asks to
  # restore the ones skipped lately.
  @listed_skipped 100

  @doc """
  The overdue costs that wait in the inbox, longest overdue first, or the #{@listed_skipped} skipped
  ones changed last, whoever skipped them.
  """
  @spec list(state(), Scope.t()) :: [map()]
  def list(:waiting, scope), do: :waiting |> items(scope) |> Enum.map(&cost/1)

  def list(:skipped, scope), do: :skipped |> items(scope) |> Enum.take(@listed_skipped) |> Enum.map(&cost/1)

  @doc "The ids of the invoices that skipping (`:waiting`) or restoring (`:skipped`) these refs changes now."
  @spec chosen_ids(state(), [String.t()], Scope.t()) :: [Ash.UUID.t()]
  def chosen_ids(state, refs, scope), do: state |> chosen(refs, scope) |> Enum.map(& &1.overdue_cost.id)

  @doc """
  Skips the costs as settled outside Firmowid. One that no longer waits in the inbox, as it was
  paid, skipped or put aside meanwhile, stays as it is. The `outcome` says so in words.
  """
  @spec skip([String.t()], Scope.t()) :: %{
          skipped: non_neg_integer(),
          left_as_is: [String.t()],
          outcome: String.t()
        }
  def skip(refs, scope) do
    chosen = chosen(:waiting, refs, scope)

    chosen
    |> invoices()
    |> Invoicing.skip_cost_invoice!(scope: scope, bulk_options: bulk_options())

    left_as_is = Enum.uniq(refs) -- Enum.map(chosen, &ref/1)

    %{
      skipped: length(chosen),
      left_as_is: left_as_is,
      outcome: outcome(length(chosen), length(left_as_is))
    }
  end

  defp outcome(0, _left), do: "Nothing was skipped: none of these costs waits in the inbox to be paid any more."

  defp outcome(skipped, 0), do: "Done. Costs skipped: #{skipped}. restore_skipped_costs undoes it."

  defp outcome(skipped, left) do
    outcome(skipped, 0) <>
      " Costs not skipped, as they no longer waited in the inbox to be paid: #{left}. They stay as they are."
  end

  @doc "Restores skipped costs, so Firmowid looks for their transfers and the inbox shows the unpaid ones again."
  @spec restore([String.t()], Scope.t()) :: %{
          restored: non_neg_integer(),
          left_as_is: [String.t()]
        }
  def restore(refs, scope) do
    chosen = chosen(:skipped, refs, scope)

    chosen
    |> invoices()
    |> Invoicing.restore_cost_invoice!(scope: scope, bulk_options: bulk_options())

    %{restored: length(chosen), left_as_is: Enum.uniq(refs) -- Enum.map(chosen, &ref/1)}
  end

  defp invoices(chosen) do
    ids = Enum.map(chosen, & &1.overdue_cost.id)
    Ash.Query.filter(CostInvoice, id in ^ids)
  end

  # Both actions check each invoice, so they cannot run as one atomic update.
  defp bulk_options, do: [strategy: :stream, transaction: :all, notify?: true, return_errors?: true, stop_on_error?: true]

  defp chosen(state, refs, scope), do: state |> items(scope) |> Enum.filter(&(ref(&1) in refs))

  # Invoices imported together have ids that differ in a few characters, and a model that copies a
  # dozen of them gets one wrong, so that cost silently drops out. Their random end is short enough.
  defp ref(%{overdue_cost: %{id: id}}), do: String.slice(id, -8, 8)

  defp items(:waiting, scope) do
    {waiting, _put_aside} =
      scope
      |> Books.items(LocalDate.today())
      |> Enum.filter(& &1[:overdue_cost])
      |> Queue.split_put_aside(scope)

    Enum.sort_by(waiting, & &1.due_on, Date)
  end

  defp items(:skipped, scope), do: Books.skipped_costs(scope, LocalDate.today())

  defp cost(%{overdue_cost: cost, invoice: invoice} = item) do
    %{
      ref: ref(item),
      cost_invoice_id: cost.id,
      number: invoice.number,
      seller: item.person,
      amount: invoice.total,
      issue_date: invoice.issued_on,
      due_date: item.due_on,
      arrived_overdue: cost.arrived_late_on != nil,
      last_changed_on: cost.changed_on
    }
  end
end
