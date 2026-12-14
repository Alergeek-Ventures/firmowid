defmodule Firmowid.Invoicing.Changes.ComputeCostInvoiceSellerDisplayName do
  @moduledoc """
  Computes a stored cost invoice seller display name from invoice contents.

  The value is system-derived and recomputable.

  A blank generation keeps the current value, or falls back to the seller when
  there is none. A failed generation fails the action, so a refresh job fails and
  reaches Sentry. With `background_retry?: true` (creating an invoice) it leaves
  the value as it is instead, for the `refresh_missing_seller_display_name` trigger,
  which also catches up once the company accepts the legal texts (`Firmowid.LLM.allowed?/1`).

  The generated seller activity is put in the changeset context as
  `:seller_activity` for `ComputeCostInvoiceDescription`.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Services.SellerDisplayNameEnrichment
  alias Firmowid.LLM

  @impl true
  def change(changeset, opts, context) do
    seller = value(changeset, :seller)

    if is_binary(seller) and seller != "" and LLM.allowed?(changeset.tenant) do
      assign_seller_display_name(changeset, opts, context)
    else
      changeset
    end
  end

  defp assign_seller_display_name(changeset, opts, context) do
    case seller_display_name_generator().generate_display_name(document(changeset),
           current_cost_invoice_id: changeset.data.id,
           ash_opts: Ash.Context.to_opts(context)
         ) do
      {:ok, %{display_name: display_name, seller_activity: seller_activity}} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:seller_display_name, display_name)
        |> Ash.Changeset.put_context(:seller_activity, seller_activity)

      {:ok, nil} ->
        maybe_fallback_to_seller(changeset)

      {:error, error} ->
        if Keyword.get(opts, :background_retry?, false),
          do: changeset,
          else: Ash.Changeset.add_error(changeset, error)
    end
  end

  defp maybe_fallback_to_seller(changeset) do
    case value(changeset, :seller_display_name) do
      current when is_binary(current) and current != "" ->
        changeset

      _ ->
        Ash.Changeset.force_change_attribute(
          changeset,
          :seller_display_name,
          value(changeset, :seller)
        )
    end
  end

  defp seller_display_name_generator do
    Application.get_env(
      :firmowid,
      :seller_display_name_enrichment_module,
      SellerDisplayNameEnrichment
    )
  end

  defp document(changeset) do
    %{
      seller: value(changeset, :seller),
      seller_address: value(changeset, :seller_address),
      seller_nip: value(changeset, :seller_nip),
      items_list: normalize_items_list(value(changeset, :items_list))
    }
  end

  defp value(changeset, field) do
    Ash.Changeset.get_attribute(changeset, field) || Map.get(changeset.data, field)
  end

  defp normalize_items_list(items_list) when is_list(items_list), do: items_list
  defp normalize_items_list(_), do: []
end
