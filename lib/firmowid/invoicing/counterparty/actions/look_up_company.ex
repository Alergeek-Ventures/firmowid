defmodule Firmowid.Invoicing.Counterparty.Actions.LookUpCompany do
  @moduledoc "Reads a Polish business's details from the public registers, as the counterparty form does."
  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Invoicing.Services.NipApiClient

  @impl true
  def run(%{arguments: %{nip: nip}}, _opts, _context) do
    case NipApiClient.fetch_org_data_by_nip(nip) do
      {:ok, company} -> {:ok, company}
      {:error, :invalid_nip} -> error("is not a valid NIP")
      {:error, :not_found} -> error("is in none of the registers")
      # The client has already reported the failure.
      {:error, _reason} -> error("could not be checked, because the registers do not answer now")
    end
  end

  defp error(message), do: {:error, InvalidArgument.exception(field: :nip, message: message)}
end
