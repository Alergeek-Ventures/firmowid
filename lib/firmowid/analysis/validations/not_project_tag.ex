defmodule Firmowid.Analysis.Validations.NotProjectTag do
  @moduledoc "Refuses to change a project's tag, which takes its name from the project."
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges
  alias Firmowid.Timetracker.Project

  require Ash.Query

  @impl true
  def validate(%{data: tag, tenant: tenant}, _opts, context) do
    # Every role that may change a tag sees all projects.
    project? =
      Project
      |> Ash.Query.filter(tag_definition_id == ^tag.id)
      |> Ash.exists?(tenant: tenant, actor: context.actor)

    if project?, do: {:error, refusal()}, else: :ok
  end

  defp refusal do
    InvalidChanges.exception(
      fields: [:name],
      message: gettext_noop("This category belongs to a project and takes its name. Rename the project instead.")
    )
  end
end
