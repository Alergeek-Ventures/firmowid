defmodule Firmowid.Invoicing.Changes.ComputeCostInvoiceDescription do
  @moduledoc """
  Computes cost invoice description from seller, its display name, the seller
  activity left in the context by `ComputeCostInvoiceSellerDisplayName` and the
  items list using OpenAI.

  The description is system-derived. A failed generation fails the action, so a
  refresh job fails and reaches Sentry. With `background_retry?: true` (creating
  an invoice) it leaves the description empty instead, for the
  `refresh_missing_description` trigger, which also catches up once the company
  accepts the legal texts (`Firmowid.LLM.allowed?/1`).
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Services.OpenAIEnrichment
  alias Firmowid.LLM

  @impl true
  def change(changeset, opts, _context) do
    seller = value(changeset, :seller)
    items_list = normalize_items_list(value(changeset, :items_list))

    cond do
      not is_binary(seller) ->
        changeset

      # Without items the model can only guess what was bought, so an existing
      # description stays.
      items_list == [] and value(changeset, :description) not in [nil, ""] ->
        changeset

      not LLM.allowed?(changeset.tenant) ->
        changeset

      true ->
        assign_description(changeset, seller, items_list, opts)
    end
  end

  defp assign_description(changeset, seller, items_list, opts) do
    document = %{
      "seller" => seller,
      "seller_display_name" => value(changeset, :seller_display_name),
      "seller_activity" => changeset.context[:seller_activity],
      "items_list" => items_list
    }

    case description_generator().generate_description(document) do
      {:ok, description} ->
        Ash.Changeset.force_change_attribute(changeset, :description, description)

      {:error, error} ->
        if Keyword.get(opts, :background_retry?, false),
          do: changeset,
          else: Ash.Changeset.add_error(changeset, error)
    end
  end

  defp description_generator do
    Application.get_env(:firmowid, :openai_enrichment_module, OpenAIEnrichment)
  end

  defp value(changeset, field) do
    Ash.Changeset.get_attribute(changeset, field) || Map.get(changeset.data, field)
  end

  defp normalize_items_list(items_list) when is_list(items_list), do: items_list
  defp normalize_items_list(_), do: []
end
