defmodule FirmowidWeb.Inbox.Utilities.Queue.UnreadFiles do
  @moduledoc """
  Cost invoice files that could not be read (`Firmowid.Blobs.Blob.UnreadCostFiles`): without them the
  cost would be missing and nothing would say so. The item leaves once the file is read again or a
  better one takes its place, and with the file itself after 14 days.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Blobs
  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Infrastructure.Components.BlobProcessingToasts

  @doc "One item per file, for admins and accountants."
  @spec items(Ash.Scope.t()) :: [Item.t()]
  def items(scope), do: [scope: scope] |> Blobs.list_unread_cost_files!() |> Enum.map(&item/1)

  defp item(file) do
    %{
      # Each failure is a new item: one removed for good must not hide the next.
      id: "unread-file-#{file.id}-#{DateTime.to_unix(file.updated_at)}",
      section: :fix,
      category: :transactions,
      side: :cost,
      icon: "file-x",
      title: gettext("We could not read the file"),
      context: nil,
      person: file.original_filename,
      facts: [
        # The row may cut the name short.
        %{label: gettext("File"), value: file.original_filename},
        %{
          label: pgettext("file that could not be read", "Reason"),
          value: BlobProcessingToasts.failure_message(file)
        },
        %{
          label: pgettext("file that could not be read", "Added"),
          value: TimeFormatter.format_date(file.inserted_at)
        }
      ],
      better_file_for: file.id,
      decisions: [
        %{
          action: :read_file_again,
          record_id: file.id,
          label: gettext("Read again"),
          row_label: pgettext("inbox row", "Read"),
          primary?: failed_on_the_way?(file)
        }
      ]
    }
  end

  # Reading broke off before anything was read from the file, as when the service that reads it does
  # not answer, so the same file may well be read next time. In the other failures the file was read
  # and lacks what an invoice needs; there a better file comes first.
  defp failed_on_the_way?(file), do: file.processing_metadata["error_code"] == "processing_failed"
end
