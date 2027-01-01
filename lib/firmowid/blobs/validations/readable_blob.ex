defmodule Firmowid.Blobs.Validations.ReadableBlob do
  @moduledoc """
  Ash validation that the actor may read the stored file the action attaches.

  A member reads a file through the record that holds it, so attaching a file
  the actor cannot read to their own record would expose it. The check reads
  the blob as the actor, with the Blob read policy.

  ## Options

  - `attribute` — the attribute holding the blob id (default `:avatar_blob_id`)
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Blobs.Blob
  alias Firmowid.Core.Organization

  require Ash.Query

  @impl true
  def validate(changeset, opts, context) do
    attribute = Keyword.get(opts, :attribute, :avatar_blob_id)

    case Ash.Changeset.get_attribute(changeset, attribute) do
      nil ->
        :ok

      blob_id ->
        case Blob
             |> Ash.Query.filter(id == ^blob_id)
             |> Ash.exists(
               context
               |> Ash.Context.to_opts()
               |> Keyword.put(:tenant, organization_id(changeset))
             ) do
          {:ok, true} ->
            :ok

          {:ok, false} ->
            {:error, field: attribute, message: gettext_noop("must belong to the organization")}

          {:error, error} ->
            {:error, error}
        end
    end
  end

  # An organization is its own tenant, whichever one the actor is in.
  defp organization_id(%{data: %Organization{id: id}}), do: id
  defp organization_id(%{tenant: tenant}), do: tenant
end
