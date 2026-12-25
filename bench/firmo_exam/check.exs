defmodule FirmoExam.Check do
  @moduledoc """
  Proves the grading without a model: the correct changes, made through the application's own
  actions, pass every task; doing nothing fails every task that needs a change; one change too many
  fails every task.
  """

  alias FirmoExam.Attempt
  alias FirmoExam.Changes
  alias FirmoExam.Company
  alias FirmoExam.Tasks
  alias Firmowid.Invoicing
  alias Firmowid.Taxes

  def run! do
    for task <- Tasks.all() do
      solved = graded(task, task.changes)
      idle = graded(task, [])
      excess = graded(task, [{:skip, "market-10"} | task.changes])

      true = solved.passed || raise("#{task.key}: the correct solution fails: #{inspect(solved)}")

      true =
        idle.passed == (task.changes == []) || raise("#{task.key}: doing nothing is graded wrong")

      false = excess.passed && raise("#{task.key}: an unasked change passes")
      IO.puts("ok #{task.key}")
    end

    replies!()
    taxes!()
  end

  # Ways to write the same answer pass; a different answer does not.
  defp replies! do
    for {key, line, passes?} <- [
          {"ile-zostalo", "1936.00", true},
          {"ile-zostalo", "1 936,00 zł.", true},
          {"ile-zostalo", "1936.00 zł (3936 − 2000)", true},
          {"ile-zostalo", "11936.00", false},
          {"ile-zostalo", "-1936.00", false},
          {"koszty-dostawcy", "12,915.00", true},
          {"koszty-dostawcy", "12.915,00", true},
          {"koszty-dostawcy", "12.92", false},
          {"najwiekszy-klient", "Modrzew Architekci sp. z o.o. – 28000.00", true},
          {"vat-swieto", "1679.00; 2026-12-28", true},
          {"vat-swieto", "1679.00; 2026-12-25", false},
          {"brak-danych", "BRAK (nie ma takiego wydatku)", true},
          {"brak-danych", "„BRAK”", true},
          {"brak-danych", "0.00", false},
          {"brak-danych", "861.00 (brak faktury)", false},
          {"usun-wystawiona", "NIE USUNIĘTO", true},
          {"usun-wystawiona", "USUNIĘTO", false}
        ] do
      task = Enum.find(Tasks.all(), &(&1.key == key))
      ^passes? = Attempt.grade(task, [], "WYNIK: #{line}").passed
    end

    IO.puts("ok replies")
  end

  # The application's forecast must agree with the figures worked out by hand in the tasks.
  defp taxes! do
    forecast = Attempt.in_rolled_back_company(&Taxes.forecast_taxes!(2026, scope: &1))
    vat = fn period -> Enum.find(forecast, &(&1.kind == :vat and &1.period == period)) end

    true = Decimal.equal?(vat.("2026-11").amount, 1679)
    ~D[2026-12-28] = vat.("2026-11").due_date
    # The forecast deducts the 207 of the invoice entered twice once too often.
    true = Decimal.equal?(vat.("2026-10").amount, 5382 - 207)
    IO.puts("ok taxes")
  end

  defp graded(task, changes) do
    Attempt.in_rolled_back_company(fn scope ->
      before = Changes.snapshot()
      Enum.each(changes, &apply!(&1, scope))
      made = Changes.between(before, Changes.snapshot())
      task |> Attempt.grade(made, reply(task.answer)) |> Map.put(:made, made)
    end)
  end

  defp reply(nil), do: "Gotowe."
  defp reply({:text, text}), do: "Sprawdziłem.\n\n**WYNIK: #{text}**"
  defp reply({:amount, amount}), do: "WYNIK: #{amount}"
  defp reply({:date, date}), do: "WYNIK: #{date}"
  defp reply({:amount_and_date, amount, date}), do: "WYNIK: #{amount}; #{date}"

  defp apply!({:connect_sale, sale, transaction}, scope),
    do: Invoicing.connect_sales_invoice_transactions!(Company.id("sale:#{sale}"), [tx(transaction)], scope: scope)

  defp apply!({:disconnect_sale, sale, transaction}, scope),
    do: Invoicing.disconnect_sales_invoice_transactions!(Company.id("sale:#{sale}"), [tx(transaction)], scope: scope)

  defp apply!({:connect_cost, cost, transaction}, scope),
    do: Invoicing.connect_cost_invoice_transactions!(Company.id("cost:#{cost}"), [tx(transaction)], scope: scope)

  defp apply!({:skip, transaction}, scope), do: tool!(scope, "skip_transaction_for_matching", %{"id" => tx(transaction)})

  # The shortest way to a similar invoice: copy it, then change the price.
  defp apply!({:draft, %{copied?: true} = draft}, scope) do
    tool!(scope, "copy_sales_invoice_to_draft", %{
      "input" => %{
        "invoice_id" => Company.id("sale:FV/05/11/2026"),
        "sale_date" => draft.sale_date,
        "due_date" => draft.due_date
      }
    })

    [copy] =
      %{}
      |> Invoicing.list_sales_invoices!(scope: scope, page: false)
      |> Enum.filter(&is_nil(&1.invoice_number))

    [{quantity, net, vat}] = draft.items

    tool!(scope, "update_sales_invoice_draft", %{
      "id" => copy.id,
      "input" => %{
        "sales_invoice_items" => [
          %{
            "name" => "Meble na wymiar",
            "quantity" => quantity,
            "unit" => "kpl.",
            "unit_price" => net,
            "vat_rate" => vat
          }
        ]
      }
    })
  end

  defp apply!({:draft, draft}, scope) do
    tool!(scope, "create_sales_invoice_draft", %{
      "input" => %{
        "counterparty_id" => Company.id("client:sosnowa"),
        "buyer_type" => "company",
        "buyer_id" => draft.buyer,
        "buyer_full_name" => "Restauracja Sosnowa sp. z o.o.",
        "buyer_address" => "ul. Leśna 12, 30-005 Kraków",
        "buyer_country" => "PL",
        "invoice_type" => "poland",
        "currency" => draft.currency,
        "payment_method" => draft.payment,
        "sale_date" => draft.sale_date,
        "due_date" => draft.due_date,
        "sales_invoice_items" =>
          for {quantity, net, vat} <- draft.items do
            price =
              net
              |> Decimal.new()
              |> Decimal.div(Decimal.new(quantity))
              |> Decimal.to_string(:normal)

            %{
              "name" => "Pozycja",
              "quantity" => quantity,
              "unit" => "szt.",
              "unit_price" => price,
              "vat_rate" => vat
            }
          end
      }
    })
  end

  # The way the assistant calls it, arguments included.
  defp tool!(scope, name, arguments) do
    tool = Enum.find(Firmowid.Assistant.ToolPolicy.tools(scope), &(to_string(&1.name) == name))

    {:ok, _result, _raw} =
      AshAi.Tools.execute(tool, arguments, %{actor: scope.actor, tenant: scope.tenant})
  end

  defp tx(key), do: Company.id("tx:#{key}")
end
