defmodule Firmowid.Events do
  @moduledoc """
  Ash domain for the centralized event log: bank account synchronizations and
  matches of transactions to invoices and expected payments.
  """
  use Ash.Domain, extensions: [AshAi]

  import Ash.Expr

  alias Firmowid.Events.Event

  require Ash.Query

  @doc """
  Returns the timestamp of the latest successful sync event for a given record.

  This API intentionally lives in the Events domain so callers don't rely on
  event-log internals (resource/action/date filters).
  """
  @spec last_successful_sync_at(
          %{
            __struct__: module(),
            organization_id: Ecto.UUID.t(),
            id: Ecto.UUID.t()
          },
          keyword()
        ) :: {:ok, DateTime.t() | nil} | {:error, term()}
  def last_successful_sync_at(%{__struct__: resource, organization_id: organization_id, id: record_id}, opts) do
    read_opts = Keyword.delete(opts, :before)

    query =
      organization_id
      |> Event.query_to_latest_successful_sync(record_id, resource, read_opts)
      |> apply_sync_before_filter(Keyword.get(opts, :before))
      |> Ash.Query.limit(1)

    case Ash.read_one(query, read_opts) do
      {:ok, %Event{occurred_at: occurred_at}} -> {:ok, occurred_at}
      {:ok, nil} -> {:ok, nil}
      {:error, reason} -> {:error, reason}
    end
  end

  defp apply_sync_before_filter(query, nil), do: query

  defp apply_sync_before_filter(query, before) do
    Ash.Query.filter(query, expr(occurred_at < ^before))
  end

  tools do
    tool :list_events, Event, :read do
      annotations title: "List bank sync and matching events",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List when bank accounts were synchronized and when invoices or expected transactions were connected to or disconnected from transactions. " <>
                    "record_id is the bank account, the invoice or the expected transaction. resource is its kind: " <>
                    "Elixir.Firmowid.Finances.BankAccount, Elixir.Firmowid.Invoicing.CostInvoice, " <>
                    "Elixir.Firmowid.Invoicing.SalesInvoice or Elixir.Firmowid.Finances.ExpectedTransaction, " <>
                    "whose links are recorded since January 2027. action is what happened: sync_from_gocardless, " <>
                    "mark_sync_failed when every attempt of a synchronization failed, connect_transactions, " <>
                    "disconnect_transactions or disconnect_all_transactions. " <>
                    "Firmowid records no other changes here and not who made them, so an empty result does not " <>
                    "mean that nothing changed. Only an administrator sees the synchronizations."

      select [:id, :record_id, :resource, :action, :occurred_at]
    end
  end

  resources do
    resource Event do
      define :read_events, action: :read
      define :list_events, action: :list
      define :list_undone_fulfilments, action: :undone_fulfilments
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end
end
