defmodule Firmowid.Core.InboxCosts do
  @moduledoc """
  The overdue costs waiting in the company's inbox, as the assistant goes through them with the
  user: which they are, removing them from the inbox for good and bringing them back
  (`Firmowid.Core.InboxSnooze`). The invoices themselves never change.

  The costs come from the inbox itself, so the assistant speaks of the ones the user sees. A cost
  with a transfer that fits it is not among them: the inbox asks to confirm that transfer instead.
  """

  alias Firmowid.Core
  alias Firmowid.Core.InboxSnooze
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Books

  require Ash.Query

  @type state :: :waiting | :removed

  @doc "The overdue costs that wait in the inbox or were removed from it for good, longest overdue first."
  @spec list(state(), Scope.t()) :: [map()]
  def list(state, scope) do
    state |> items(scope) |> Enum.sort_by(& &1.due_on, Date) |> Enum.map(&cost/1)
  end

  @doc """
  Removes the costs from the inbox for the whole company. One that no longer waits there, as it was
  paid or a colleague put it aside meanwhile, stays as it is. The `outcome` says so in words.
  """
  @spec remove([String.t()], Scope.t()) :: %{
          removed: non_neg_integer(),
          left_as_is: [String.t()],
          outcome: String.t()
        }
  def remove(refs, scope) do
    chosen = chosen(:waiting, refs, scope)

    chosen
    |> Enum.map(&%{item_id: &1.id})
    |> Core.snooze_inbox_items!(
      scope: scope,
      bulk_options: [transaction: :all, notify?: true, return_errors?: true]
    )

    left_as_is = Enum.uniq(refs) -- Enum.map(chosen, &ref/1)

    %{
      removed: length(chosen),
      left_as_is: left_as_is,
      outcome: outcome(length(chosen), length(left_as_is))
    }
  end

  defp outcome(0, _left), do: "Nothing was removed: none of these costs waits in the inbox to be paid any more."

  defp outcome(removed, 0) do
    "Done after the user's approval. Costs removed from the inbox: #{removed}. restore_costs_to_inbox brings them back."
  end

  defp outcome(removed, left) do
    outcome(removed, 0) <>
      " Costs not removed, as they no longer waited there to be paid: #{left}. They stay as they are."
  end

  @doc "Brings the costs removed from the inbox for good back to it."
  @spec restore([String.t()], Scope.t()) :: %{
          restored: non_neg_integer(),
          left_as_is: [String.t()]
        }
  def restore(refs, scope) do
    chosen = chosen(:removed, refs, scope)
    item_ids = Enum.map(chosen, & &1.id)

    InboxSnooze
    |> Ash.Query.filter(item_id in ^item_ids and is_nil(until))
    |> Core.restore_inbox_item!(
      scope: scope,
      bulk_options: [notify?: true, return_errors?: true]
    )

    %{restored: length(chosen), left_as_is: Enum.uniq(refs) -- Enum.map(chosen, &ref/1)}
  end

  defp chosen(state, refs, scope), do: state |> items(scope) |> Enum.filter(&(ref(&1) in refs))

  # Invoices imported together have ids that differ in a few characters, and a model that copies a
  # dozen of them gets one wrong, so that cost silently drops out. Their random end is short enough.
  defp ref(%{overdue_cost: %{id: id}}), do: String.slice(id, -8, 8)

  defp items(state, scope) do
    {waiting, put_aside} =
      scope
      |> Books.items(LocalDate.today())
      |> Enum.filter(& &1[:overdue_cost])
      |> Queue.split_put_aside(scope)

    case state do
      :waiting -> waiting
      :removed -> for {item, %{until: nil}} <- put_aside, do: item
    end
  end

  defp cost(%{overdue_cost: cost, invoice: invoice} = item) do
    %{
      ref: ref(item),
      cost_invoice_id: cost.id,
      number: invoice.number,
      seller: item.person,
      amount: invoice.total,
      issue_date: invoice.issued_on,
      due_date: item.due_on,
      arrived_overdue: cost.arrived_late_on != nil
    }
  end
end
