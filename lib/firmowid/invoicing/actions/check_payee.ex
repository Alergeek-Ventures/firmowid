defmodule Firmowid.Invoicing.Actions.CheckPayee do
  @moduledoc """
  Checks the account of a payment before it is made: in the VAT white list and against the
  seller's earlier invoices (`Firmowid.Invoicing.SellerAccount`). Saves nothing.

  The white list answers "no" also for a seller it does not have, and for an exempt one, who need
  not report the account. So the VAT status comes first, the account is asked about only when the
  register has the seller, and a "no" is a warning only for an active VAT payer.
  """

  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Core.Nip
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Core.Services.VatApiClient
  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Degradation
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SellerAccount
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  # The register's daily limit is shared by every company.
  @checks_per_day 200

  @impl true
  def run(input, _opts, context) do
    # The policy has let this actor into this company. `Scope.new!/2` would refuse the service
    # account of a company's API key.
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    with {:ok, payment} <- payment(input.arguments, scope),
         {:ok, nip} <- nip(payment.effective_seller_nip),
         {:ok, account, kind} <- account(payment.effective_account_number) do
      {:ok,
       %{
         seller: Map.get(payment, :effective_seller_display_name),
         nip: nip,
         account_number: account
       }
       |> Map.merge(register(nip, account, kind, scope))
       |> Map.merge(earlier_invoices(SellerAccount.compare(payment, scope)))}
    end
  end

  defp payment(%{cost_invoice_id: id} = arguments, scope) when is_binary(id) do
    # Leaving the other arguments out in silence would answer about the wrong payee. A client may
    # send them empty.
    if arguments[:nip] || arguments[:account_number] do
      invalid(
        :cost_invoice_id,
        "comes alone; for another account than the invoice's give nip and account_number"
      )
    else
      Invoicing.get_cost_invoice(id,
        load: [:effective_seller_nip, :effective_account_number, :effective_seller_display_name],
        scope: scope
      )
    end
  end

  # A payment without its invoice is compared with every invoice up to today.
  defp payment(%{nip: nip, account_number: account}, _scope) when is_binary(nip) and is_binary(account) do
    {:ok,
     %{
       id: nil,
       effective_seller_nip: nip,
       effective_account_number: account,
       issue_date: LocalDate.today()
     }}
  end

  defp payment(_arguments, _scope), do: invalid(:cost_invoice_id, "is needed, or both nip and account_number")

  # `Nip.valid?/1` drops letters, so another country's VAT number could pass for a Polish NIP.
  defp nip(nip) do
    with true <- is_binary(nip),
         [_all, digits] <-
           Regex.run(~r/\A(?:PL)?(\d{10})\z/i, String.replace(nip, ~r/[^[:alnum:]]/u, "")),
         true <- Nip.valid?(digits) do
      {:ok, digits}
    else
      _ ->
        invalid(:nip, "is missing or is not a valid Polish NIP, so the payee cannot be checked")
    end
  end

  defp account(number) do
    account = AccountNumber.key(number)

    cond do
      is_nil(account) ->
        invalid(:account_number, "is missing: the invoice gives no account to check")

      account =~ ~r/^\d{26}$/ and ValidateIban.valid?("PL" <> account) ->
        {:ok, account, :polish}

      ValidateIban.valid?(account) and not String.starts_with?(account, "PL") ->
        {:ok, account, :foreign}

      true ->
        invalid(:account_number, "is not a valid account number; compare it with the invoice")
    end
  end

  defp register(nip, account, kind, scope) do
    case VatApiClient.fetch_status(nip) do
      {:ok, "C"} ->
        Map.put(account_in_register(nip, account, kind, scope, :not_listed), :vat_status, :active)

      {:ok, "Z"} ->
        nip
        |> account_in_register(account, kind, scope, :not_an_active_vat_payer)
        |> Map.put(:vat_status, :exempt)

      {:ok, "I"} ->
        %{vat_status: :invalid_nip, account_in_register: :not_an_active_vat_payer}

      {:ok, code} when code in ["N", "B"] ->
        %{vat_status: :not_registered, account_in_register: :not_an_active_vat_payer}

      # "X", the service is inactive, or an answer the specification does not name.
      {:ok, code} ->
        Map.put(unavailable({:white_list_status, code}), :vat_status, :unavailable)

      {:error, reason} ->
        Map.put(unavailable(reason), :vat_status, :unavailable)
    end
  end

  defp account_in_register(_nip, _account, :foreign, _scope, _no), do: %{account_in_register: :not_a_polish_account}

  defp account_in_register(nip, account, :polish, scope, no) do
    with :ok <- count_check(scope),
         {:ok, answer} <- VatApiClient.check_account(nip, account) do
      %{
        account_in_register: if(answer.listed?, do: :listed, else: no),
        register_answered_at: answer.answered_at,
        register_confirmation: answer.request_id
      }
    else
      {:error, :company_limit} ->
        %{account_in_register: :daily_limit}

      # The app's share is used up for every company, which must be seen.
      {:error, :rate_limited} ->
        Degradation.report(:rate_limited, :payee_check)
        %{account_in_register: :daily_limit}

      {:error, reason} ->
        unavailable(reason)
    end
  end

  defp count_check(scope) do
    case CompanyLookupRateLimiter.hit(
           # A limiter's day starts at midnight UTC, the register's in Poland.
           "payee:#{scope.tenant}:#{LocalDate.today()}",
           to_timeout(day: 1),
           @checks_per_day
         ) do
      {:allow, _count} -> :ok
      {:deny, _retry_after} -> {:error, :company_limit}
    end
  end

  defp unavailable(reason) do
    Degradation.report(reason, :payee_check)
    %{account_in_register: :unavailable}
  end

  defp earlier_invoices({:other_account, previous}) do
    %{
      earlier_invoices: :other_account,
      previous_account: AccountNumber.key(previous.account_number),
      previous_account_on: previous.issue_date
    }
  end

  defp earlier_invoices(comparison), do: %{earlier_invoices: comparison}

  defp invalid(field, message), do: {:error, InvalidArgument.exception(field: field, message: message)}
end
