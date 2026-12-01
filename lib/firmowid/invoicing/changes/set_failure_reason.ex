defmodule Firmowid.Invoicing.Changes.SetFailureReason do
  @moduledoc """
  Writes why a Stripe job failed, from the action's `:error` argument, into the given attribute,
  so the company reads it in the Stripe history. Only the reasons are kept: the error class's
  bread crumbs and stack trace are for Sentry, not for the company.
  """

  use Ash.Resource.Change

  @impl true
  def init(opts) do
    if is_atom(opts[:attribute]), do: {:ok, opts}, else: {:error, "attribute is required"}
  end

  @impl true
  def change(changeset, opts, _context) do
    %{errors: errors} =
      changeset |> Ash.Changeset.get_argument(:error) |> Ash.Error.to_error_class()

    reason =
      Enum.map_join(errors, " ", fn error ->
        error |> Map.put(:bread_crumbs, []) |> Exception.message() |> String.trim()
      end)

    Ash.Changeset.force_change_attribute(changeset, opts[:attribute], reason)
  end
end
