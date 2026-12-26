defmodule Firmowid.Invoicing.Changes.MergeDuplicate do
  @moduledoc """
  Merges the counterparty in the `duplicate_id` argument into the changed one, in the action's
  transaction: its invoices, projects, third-party relations and confirmed categories move, its
  numbers and the details the other one lacks are taken over, and it is archived.

  Two counterparties that both have a number (NIP, EU VAT, internal ID or PESEL) are two clients
  and are refused, as are a company and a person. Issued invoices keep the data they state.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Analysis.Services.CounterpartyCategories
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.Services.CounterpartyReferences
  alias Firmowid.Scope

  require Ash.Query

  # The tax ID with what belongs to it: its country and what the registers said about it.
  @tax_id_fields ~w(tax_id normalized_tax_id country vat_id_status vat_id_checked_at nip_registers)a
  @other_number_fields ~w(internal_id pesel)a
  @detail_fields ~w(krs regon email phone address description website_domain)a
  @mail_fields ~w(is_different_mail_address mail_address mail_country)a

  @doc "The numbers that identify a counterparty, with the fields that go with them."
  @spec number_fields() :: [atom()]
  def number_fields, do: @tax_id_fields ++ @other_number_fields

  @doc "Whether two counterparties may be one client saved twice, or why not, in English for Gettext."
  @spec check(Counterparty.t(), Counterparty.t()) :: :ok | {:error, String.t()}
  def check(%{id: id}, %{id: id}), do: {:error, gettext_noop("Choose two different counterparties.")}

  def check(one, other) do
    cond do
      one.archived_at || other.archived_at ->
        {:error, gettext_noop("Only active counterparties can be merged. Restore the archived one first.")}

      one.type != other.type ->
        {:error, gettext_noop("A company and a private individual cannot be merged.")}

      numbered?(one) and numbered?(other) ->
        {:error, gettext_noop("Both counterparties have their own number, so they are two different clients.")}

      true ->
        :ok
    end
  end

  @doc "Whether the counterparty has a number that tells it from any other."
  @spec numbered?(Counterparty.t()) :: boolean()
  def numbered?(counterparty), do: Enum.any?([counterparty.tax_id, counterparty.internal_id, counterparty.pesel])

  @doc "What the counterparty that stays takes over from the duplicate: its numbers and the details it lacks itself."
  @spec taken_over(Counterparty.t(), Counterparty.t()) :: map()
  def taken_over(kept, duplicate) do
    details =
      for field <- @other_number_fields ++ @detail_fields,
          Map.fetch!(kept, field) in [nil, ""],
          value = Map.fetch!(duplicate, field),
          value != "",
          into: %{},
          do: {field, value}

    details
    |> Map.merge(if duplicate.tax_id, do: Map.take(duplicate, @tax_id_fields), else: %{})
    |> Map.merge(
      if duplicate.is_different_mail_address and !kept.is_different_mail_address,
        do: Map.take(duplicate, @mail_fields),
        else: %{}
    )
  end

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      opts = Ash.Context.to_opts(context)
      duplicate_id = Ash.Changeset.get_argument(changeset, :duplicate_id)

      with {:ok, kept, duplicate} <- lock(changeset.data.id, duplicate_id, opts),
           :ok <- check(kept, duplicate),
           # Before the invoices move, while they still tell whose name is whose.
           :ok <- CounterpartyCategories.merge(kept.id, duplicate.id, scope(context)),
           {:ok, _closed, notifications} <-
             Invoicing.close_merged_counterparty(
               duplicate,
               %{merged_into_id: kept.id},
               Keyword.put(opts, :return_notifications?, true)
             ) do
        CounterpartyReferences.move(duplicate, kept.id)

        {Ash.Changeset.force_change_attributes(changeset, taken_over(kept, duplicate)), %{notifications: notifications}}
      else
        {:error, message} when is_binary(message) ->
          Ash.Changeset.add_error(changeset, field: :duplicate_id, message: message)

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  # Locked in one order, so two merges of the same pair queue and the later one sees the first.
  defp lock(kept_id, duplicate_id, opts) do
    Counterparty
    |> Ash.Query.filter(id in ^[kept_id, duplicate_id])
    |> Ash.Query.sort(:id)
    |> Ash.Query.lock(:for_update)
    |> Ash.read(opts)
    |> case do
      {:ok, counterparties} ->
        kept = Enum.find(counterparties, &(&1.id == kept_id))
        duplicate = Enum.find(counterparties, &(&1.id == duplicate_id))

        if kept && duplicate,
          do: {:ok, kept, duplicate},
          else: {:error, gettext_noop("This counterparty no longer exists.")}

      {:error, error} ->
        {:error, error}
    end
  end

  defp scope(context), do: %Scope{actor: context.actor, tenant: context.tenant}
end
