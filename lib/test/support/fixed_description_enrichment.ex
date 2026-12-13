defmodule Firmowid.Test.Support.FixedDescriptionEnrichment do
  @moduledoc """
  Cost invoice description generator for tests: always describes the invoice the
  same way. Tests never reach OpenAI, whose failure would fail the refresh job.
  """

  @spec generate_description(map()) :: {:ok, String.t()}
  def generate_description(_document), do: {:ok, "Zakup testowy"}
end
