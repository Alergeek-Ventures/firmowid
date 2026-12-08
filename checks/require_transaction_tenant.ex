defmodule Checks.RequireTransactionTenant do
  @moduledoc """
  Requires every transaction the application opens to name the company it writes in.

  A transaction in a company holds the company's row before anything else
  (`Firmowid.Repo.reference_organization/1`), so the company's deletion, which locks
  that row first, never waits for the transaction while the transaction waits for
  it (see the lock order in `Firmowid.Core`). Ash transactions with a tenant take
  that hold on their own; this check reports the transactions that may not:

    * `Ash.transact/3` without a `tenant:` option;
    * `Ash.DataLayer.transaction/3-5` without a literal reason map with a `:tenant`
      key, the reason being what carries the tenant to the repo;
    * `Firmowid.Repo.transaction/2` and `Firmowid.Repo.transact/2`.

  A transaction that holds the company itself, or that writes in no company,
  disables the check on its line with a comment saying why.

  ## Example

      # Bad
      Ash.transact([SalesInvoice, CostInvoice], fn -> ... end)

      # Good
      Ash.transact([SalesInvoice, CostInvoice], fn -> ... end, tenant: scope.tenant)
  """

  use Credo.Check,
    base_priority: :higher,
    category: :warning,
    param_defaults: [files: %{included: ["lib/**/*.ex"], excluded: ["lib/test/**/*.ex"]}],
    explanations: [check: @moduledoc]

  @impl true
  def run(%SourceFile{} = source_file, params \\ []) do
    issue_meta = IssueMeta.for(source_file, params)
    aliases = aliases(source_file)

    Credo.Code.prewalk(source_file, &traverse(&1, &2, aliases, issue_meta))
  end

  defp traverse({{:., _, [{:__aliases__, _, parts}, function]}, meta, args} = ast, issues, aliases, issue_meta) do
    case issue(expand(parts, aliases), function, args) do
      nil ->
        {ast, issues}

      {trigger, message} ->
        {ast,
         [
           format_issue(issue_meta, message: message, line_no: meta[:line], trigger: trigger)
           | issues
         ]}
    end
  end

  defp traverse(ast, issues, _aliases, _issue_meta), do: {ast, issues}

  defp issue([:Ash], function, args) when function in [:transact, :transaction] do
    if Enum.any?(args, &tenant_option?/1),
      do: nil,
      else:
        {"Ash.#{function}",
         "Pass `tenant:` to `Ash.#{function}` so the transaction holds its company's row first " <>
           "(see the lock order in `Firmowid.Core`). A transaction in no company disables this check " <>
           "on its line, saying why."}
  end

  defp issue([:Ash, :DataLayer], :transaction, args) do
    if Enum.any?(args, &tenant_reason?/1),
      do: nil,
      else:
        {"Ash.DataLayer.transaction",
         "Put `tenant:` in the reason map of `Ash.DataLayer.transaction`, or use " <>
           "`Ash.transact(..., tenant: organization_id)`, so the transaction holds its company's row " <>
           "first (see the lock order in `Firmowid.Core`). A transaction in no company disables this " <>
           "check on its line, saying why."}
  end

  defp issue([:Firmowid, :Repo], function, _args) when function in [:transact, :transaction] do
    {"Repo.#{function}",
     "Open the transaction with `Ash.transact(..., tenant: organization_id)` instead of " <>
       "`Repo.#{function}`, or call `Firmowid.Repo.reference_organization/1` first in it and disable " <>
       "this check on its line, saying why (see the lock order in `Firmowid.Core`)."}
  end

  defp issue(_module, _function, _args), do: nil

  defp tenant_option?(options) when is_list(options), do: Enum.any?(options, &match?({:tenant, _value}, &1))

  defp tenant_option?(_arg), do: false

  defp tenant_reason?({:%{}, _, pairs}), do: tenant_option?(pairs)
  defp tenant_reason?(_arg), do: false

  # A call through an alias names the module by the alias's last part, or by its
  # `as:` name: `Repo.transaction` after `alias Firmowid.Repo` is `Firmowid.Repo`.
  defp expand([first | rest] = parts, aliases) do
    case Map.fetch(aliases, first) do
      {:ok, full} -> full ++ rest
      :error -> parts
    end
  end

  defp aliases(source_file) do
    Credo.Code.prewalk(source_file, &collect_alias/2, %{})
  end

  defp collect_alias({:alias, _, [{:__aliases__, _, parts}]} = ast, aliases),
    do: {ast, Map.put(aliases, List.last(parts), parts)}

  defp collect_alias({:alias, _, [{:__aliases__, _, parts}, [as: {:__aliases__, _, [name]}]]} = ast, aliases),
    do: {ast, Map.put(aliases, name, parts)}

  defp collect_alias({:alias, _, [{{:., _, [{:__aliases__, _, base}, :{}]}, _, children}]} = ast, aliases) do
    grouped =
      for {:__aliases__, _, parts} <- children, into: %{}, do: {List.last(parts), base ++ parts}

    {ast, Map.merge(aliases, grouped)}
  end

  defp collect_alias(ast, aliases), do: {ast, aliases}
end
