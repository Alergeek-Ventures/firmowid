defmodule FirmowidWeb.Management.Controllers.DelegationArchive do
  @moduledoc """
  Streams a ZIP with all documents of a settled business trip: the signed order, the signed
  settlement and every proof of expenses.
  """

  use FirmowidWeb, :controller

  alias Firmowid.Delegations
  alias Firmowid.Invoicing.Services.MonthDownloadEntries
  alias FirmowidWeb.Delegations.Utilities.SettlementDocument

  def download(conn, %{"employee_id" => employee_id, "reference" => reference}) do
    # A settlement returned for correction keeps its old signed file, so only the statuses the
    # settlement view shows are downloadable.
    with true <- conn.assigns.current_user.member.role == :admin,
         {:ok,
          %{member_id: ^employee_id, status: status, signed_settlement_blob_id: blob_id} =
            delegation}
         when status in [:submitted, :complete] and not is_nil(blob_id) <-
           Delegations.get_delegation_by_reference(reference,
             scope: conn.assigns.ash_scope,
             not_found_error?: false,
             load: [
               signed_command_blob: [:url],
               signed_settlement_blob: [:url],
               expenses: [blob: [:url], statement_blob: [:url], related_blobs: [:url]]
             ]
           ) do
      number = "#{delegation.settlement_sequence}-#{delegation.settlement_year}"

      delegation.signed_command_blob
      |> order_entries(number)
      |> Enum.concat([
        [
          source: {:url, delegation.signed_settlement_blob.url},
          path: SettlementDocument.filename(delegation)
        ]
        | proof_entries(SettlementDocument.build(delegation, nil, nil).attachments)
      ])
      |> Packmatic.build_stream()
      |> Packmatic.Conn.send_chunked(conn, "Delegacja_#{number}.zip")
    else
      _missing -> conn |> put_status(:not_found) |> text(gettext("Settlement not found."))
    end
  end

  # Approval always stores the signed order, but the column is optional and trips seeded for
  # development have none.
  defp order_entries(nil, _number), do: []

  defp order_entries(blob, number), do: [[source: {:url, blob.url}, path: "Polecenie_wyjazdu_#{number}.pdf"]]

  # Employees name their uploads freely, so names are reduced to safe characters and numbered
  # when they repeat.
  defp proof_entries(blobs) do
    blobs
    |> Enum.map_reduce(MapSet.new(), fn blob, taken ->
      name = unique_name(safe_name(blob.original_filename), taken, 1)
      {[source: {:url, blob.url}, path: "zalaczniki/#{name}"], MapSet.put(taken, name)}
    end)
    |> elem(0)
  end

  defp safe_name(filename) do
    extension =
      filename |> Path.extname() |> String.downcase() |> String.replace(~r/[^a-z0-9.]/, "")

    filename
    |> Path.rootname()
    |> MonthDownloadEntries.clean_filename()
    |> String.replace(~r/[^a-z0-9_-]/, "_")
    |> Kernel.<>(extension)
  end

  defp unique_name(name, taken, attempt) do
    candidate =
      if attempt == 1, do: name, else: "#{Path.rootname(name)}_#{attempt}#{Path.extname(name)}"

    if MapSet.member?(taken, candidate),
      do: unique_name(name, taken, attempt + 1),
      else: candidate
  end
end
