defmodule Firmowid.Test.Support.BlankSellerDisplayNameEnrichment do
  @moduledoc """
  Seller display name generator for tests: answers with no name, so a cost invoice
  shows its seller. Tests never reach OpenAI, whose failure would fail the refresh job.
  """

  @spec generate_display_name(map(), keyword()) :: {:ok, nil}
  def generate_display_name(_document, _opts), do: {:ok, nil}
end
