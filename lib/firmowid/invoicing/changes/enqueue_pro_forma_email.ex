defmodule Firmowid.Invoicing.Changes.EnqueueProFormaEmail do
  @moduledoc """
  Marks a pro forma's e-mail as being sent and queues it in the same transaction.

  A failure to queue it rolls the action back, so a pro forma never waits for an e-mail nobody sends.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Workers.ProFormaEmailWorker

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.force_change_attribute(:email_status, :sending)
    |> Ash.Changeset.after_action(fn _changeset, pro_forma ->
      %{"organization_id" => pro_forma.organization_id, "pro_forma_invoice_id" => pro_forma.id}
      |> ProFormaEmailWorker.new()
      |> Firmowid.Oban.insert(skip_organization_id: true)
      |> case do
        {:ok, _job} -> {:ok, pro_forma}
        {:error, error} -> {:error, error}
      end
    end)
  end
end
