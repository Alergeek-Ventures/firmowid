defmodule Firmowid.Assistant.Changes.CoverSummarized do
  @moduledoc """
  Puts what a new summary covers under it.

  When any of it is gone or covered already, the user deleted a note or another job summarized
  it while the model was writing, so the summary is not saved.
  """
  use Ash.Resource.Change

  alias Firmowid.Assistant.Note

  require Ash.Query

  @impl true
  def change(changeset, _opts, context) do
    ids = Ash.Changeset.get_argument(changeset, :summarized_ids)

    Ash.Changeset.after_action(changeset, fn _changeset, summary ->
      Note
      |> Ash.Query.filter(id in ^ids)
      |> Note.put_under(summary.id, %{},
        actor: context.actor,
        tenant: context.tenant,
        context: context.source_context,
        bulk_options: [
          strategy: :atomic,
          return_records?: true,
          return_errors?: true,
          stop_on_error?: true
        ]
      )
      |> Note.all_or_stale(ids, summary)
    end)
  end
end
