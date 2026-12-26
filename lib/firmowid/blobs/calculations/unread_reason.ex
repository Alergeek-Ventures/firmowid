defmodule Firmowid.Blobs.Calculations.UnreadReason do
  @moduledoc """
  Says why a file could not be read, for the assistant and AI clients. The application shows the
  same reason in the user's language (`FirmowidWeb.Infrastructure.Components.BlobProcessingToasts`).
  """
  use Ash.Resource.Calculation

  @impl true
  def load(_query, _opts, _context), do: [:processing_state, :processing_metadata]

  @impl true
  def calculate(records, _opts, _context), do: Enum.map(records, &reason/1)

  defp reason(%{processing_state: :failed, processing_metadata: %{"unreadable_fields" => [_ | _] = fields}}),
    do: "Could not read from the file: #{Enum.join(fields, ", ")}."

  defp reason(%{processing_state: :failed, processing_metadata: metadata}), do: metadata["error_message"]

  defp reason(_read_or_waiting), do: nil
end
