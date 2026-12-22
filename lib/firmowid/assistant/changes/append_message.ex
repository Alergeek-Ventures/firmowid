defmodule Firmowid.Assistant.Changes.AppendMessage do
  @moduledoc """
  Creates a user message through the session in the same transaction as its job, with the files
  attached to it. The message keeps each file's id and name, which outlive the file.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    text = Ash.Changeset.get_argument(changeset, :text)

    attachments =
      changeset
      |> Ash.Changeset.get_argument(:attachments)
      |> Enum.map(&Map.put(&1, :id, Ash.UUIDv7.generate()))

    text_parts = if text, do: [%{"type" => "text", "text" => text}], else: []

    file_parts =
      Enum.map(attachments, &%{"type" => "file", "id" => &1.id, "name" => &1.file_name})

    case {text, attachments} do
      {nil, []} ->
        Ash.Changeset.add_error(changeset, field: :text, message: "is required")

      _message ->
        changeset
        |> Ash.Changeset.force_change_attribute(
          :title,
          Ash.Changeset.get_attribute(changeset, :title) ||
            String.slice(text || hd(attachments).file_name, 0, 100)
        )
        |> Ash.Changeset.manage_relationship(
          :messages,
          %{role: :user, parts: text_parts ++ file_parts},
          type: :create
        )
        |> Ash.Changeset.manage_relationship(:attachments, attachments, type: :create)
    end
  end
end
