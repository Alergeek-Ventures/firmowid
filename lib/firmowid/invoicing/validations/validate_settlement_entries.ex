defmodule Firmowid.Invoicing.Validations.ValidateSettlementEntries do
  @moduledoc """
  Checks the charges and deductions given to an invoice against the FA(3) `Rozliczenie` limits:
  each a charge or a deduction with a positive amount below 10^14 of at most two decimal places and a reason
  of at most 256 characters, and at most 100 charges and 100 deductions.

  Runs after `Changes.PrepareSettlementEntries`, on its attribute maps.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Ash.Error.Changes.InvalidAttribute

  @max_per_kind 100
  # FA(3) TKwotowy holds at most 16 digits before the decimal point; below 10^14 an entry also
  # keeps the sum of 100 of them in range, like the parser's limit on unit prices.
  @max_amount Decimal.new("100000000000000")

  @doc "Returns an error on each invalid entry field and on a kind with too many entries."
  @spec validate(Ash.Changeset.t(), keyword(), Ash.Resource.Validation.Context.t()) ::
          :ok | {:error, [Exception.t()]}
  @impl true
  def validate(changeset, _opts, _context) do
    entries = changeset |> Ash.Changeset.get_argument(:settlement_entries) |> List.wrap()

    errors =
      Enum.flat_map(entries, &entry_errors/1) ++
        Enum.flat_map([:charge, :deduction], &count_error(entries, &1))

    case errors do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  defp entry_errors(entry) do
    path = [:settlement_entries, entry.index]

    amount_errors =
      if valid_amount?(Map.get(entry, :amount)),
        do: [],
        else: [
          InvalidAttribute.exception(
            field: :amount,
            path: path,
            message: gettext_noop("Enter an amount greater than zero with at most two decimal places.")
          )
        ]

    reason_errors =
      if valid_reason?(Map.get(entry, :reason)),
        do: [],
        else: [
          InvalidAttribute.exception(
            field: :reason,
            path: path,
            message: gettext_noop("Enter a reason of at most 256 characters.")
          )
        ]

    kind_errors =
      if to_string(Map.get(entry, :kind)) in ["charge", "deduction"],
        do: [],
        else: [
          InvalidAttribute.exception(
            field: :kind,
            path: path,
            message: gettext_noop("Choose a charge or a deduction.")
          )
        ]

    kind_errors ++ amount_errors ++ reason_errors
  end

  defp valid_amount?(amount) do
    case Decimal.cast(amount) do
      {:ok, decimal} ->
        Decimal.gt?(decimal, 0) and Decimal.lt?(decimal, @max_amount) and
          Decimal.scale(Decimal.normalize(decimal)) <= 2

      :error ->
        false
    end
  end

  defp valid_reason?(reason) when is_binary(reason) do
    trimmed = String.trim(reason)
    trimmed != "" and String.length(trimmed) <= 256
  end

  defp valid_reason?(_reason), do: false

  defp count_error(entries, kind) do
    if Enum.count(entries, &(to_string(Map.get(&1, :kind)) == to_string(kind))) > @max_per_kind do
      [
        InvalidArgument.exception(
          field: :settlement_entries,
          message: gettext_noop("An invoice can have at most 100 charges and 100 deductions.")
        )
      ]
    else
      []
    end
  end
end
