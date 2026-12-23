defmodule FirmowidWeb.Inbox.Utilities.Queue.Format do
  @moduledoc "How the items about money write amounts, companies and transfers."

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances.Transaction
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

  @doc "What the opened row shows of a transfer, received (`:sales`) or sent (`:cost`)."
  @spec transfer_facts(Transaction.t(), :sales | :cost) :: [Item.fact()]
  def transfer_facts(transaction, side) do
    account = transaction.bank_account

    Enum.filter(
      [
        %{label: gettext("Transfer"), value: money(transaction.amount)},
        if(side == :sales,
          do: fact(gettext("From"), transaction.debtor_name),
          else: fact(gettext("To"), transaction.creditor_name)
        ),
        fact(gettext("Title"), transaction.remittance_information_unstructured),
        %{label: gettext("Date"), value: Calendar.strftime(transaction.booking_date, "%d.%m.%Y")},
        %{
          label: gettext("Account"),
          value: account.name || account.institution_name || "",
          bank: account
        }
      ],
      & &1
    )
  end

  defp fact(_label, value) when value in [nil, ""], do: nil
  defp fact(label, value), do: %{label: label, value: value}

  @doc "An amount as the rows show it, without its sign."
  @spec money(Money.t()) :: String.t()
  def money(amount), do: Money.to_string!(Money.abs(amount), minimum_grouping_digits: 1)

  @doc "An amount as a bank's transfer form takes it."
  @spec plain_amount(Money.t()) :: String.t()
  def plain_amount(amount), do: amount |> Money.abs() |> Money.to_decimal() |> Decimal.to_string(:normal)

  @doc """
  A company's name with its legal form shortened.

  Spelled out in the registers, legal forms take most of a narrow line:
  "ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ" reads "ACME sp. z o.o.",
  the name itself keeps its case. Longer forms come first, as they contain
  the shorter ones.
  """
  @spec short_legal_forms(String.t() | nil) :: String.t() | nil
  def short_legal_forms(nil), do: nil

  # sobelow_skip ["DOS.Regex"]
  # Patterns are built from the literal legal forms below, not user input.
  def short_legal_forms(name) do
    Enum.reduce(
      [
        {"prosta spółka akcyjna", "P.S.A."},
        {"spółka z ograniczoną odpowiedzialnością", "sp. z o.o."},
        {"spółka komandytowo-akcyjna", "S.K.A."},
        {"spółka komandytowa", "sp.k."},
        {"spółka jawna", "sp.j."},
        {"spółka partnerska", "sp.p."},
        {"spółka akcyjna", "S.A."},
        {"spółka cywilna", "s.c."}
      ],
      name,
      fn {form, short}, name ->
        String.replace(name, Regex.compile!("(?<!\\p{L})#{form}(?!\\p{L})", "iu"), short)
      end
    )
  end
end
