defmodule Firmowid.Invoicing.Validations.ValidateSellerAccountForTransfer do
  @moduledoc """
  Requires seller bank account number only for transfer payments.

  For `:cash` and `:card`, account number is optional.

  ## Options

    * `:payment_method_field` — payment method attribute name (default: `:payment_method`)
    * `:seller_account_field` — seller account attribute name (default: `:seller_account_number`)
    * `:optional?` — as FA(3) allows, a transfer may state no account, and any payment method,
      or none, may state one; an account that is stated is still checked (default: `false`)
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  @impl true
  def validate(changeset, opts, _context) do
    payment_method_field = opts[:payment_method_field] || :payment_method
    seller_account_field = opts[:seller_account_field] || :seller_account_number

    payment_method = Ash.Changeset.get_attribute(changeset, payment_method_field)
    seller_account_number = Ash.Changeset.get_attribute(changeset, seller_account_field)

    cond do
      Keyword.get(opts, :optional?, false) ->
        if String.trim(seller_account_number || "") == "",
          do: :ok,
          else: validate_account_length(compact(seller_account_number), seller_account_field)

      payment_method == :transfer ->
        validate_transfer_account(compact(seller_account_number), seller_account_field)

      true ->
        :ok
    end
  end

  defp validate_transfer_account("", field),
    do: {:error, field: field, message: gettext_noop("The account number is required for a bank transfer")}

  defp validate_transfer_account(account_number, field), do: validate_account_length(account_number, field)

  defp validate_account_length(account_number, field) do
    if String.length(account_number) in 10..34,
      do: :ok,
      else: {:error, field: field, message: gettext_noop("The account number must be between 10 and 34 characters")}
  end

  @doc """
  Removes the spaces and dashes an account number may be written with. The length is checked,
  and the number is sent to KSeF, without them.
  """
  @spec compact(String.t() | nil) :: String.t()
  def compact(nil), do: ""
  def compact(value), do: String.replace(value, ~r/[\s-]/u, "")
end
