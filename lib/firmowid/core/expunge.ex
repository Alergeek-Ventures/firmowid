defmodule Firmowid.Core.Expunge do
  @moduledoc """
  Row selection shared by the expungers of tokens and codes.

  An expunger deletes in bulk with no order, so it must never wait for a row lock:
  ending a connection (`Firmowid.Core.OauthConsent.Disconnection`) takes its locks
  row by row, and an expunger that waited for one of them could join that order and
  deadlock with it. `only_unlocked/2` keeps the rows the statement locks at once and
  leaves the rows another transaction holds locked to the next run.
  """

  @doc """
  A filter keeping only `table` rows that this statement locks without waiting.

  The correlated subquery locks each candidate row `FOR UPDATE SKIP LOCKED`: it takes
  the lock when no other transaction holds it and matches nothing otherwise, so the
  enclosing delete has already locked every row it removes. `primary_key` names the
  column the subquery correlates on and the attribute the filter reads.
  """
  defmacro only_unlocked(table, primary_key \\ :id)
           when is_binary(table) and is_atom(primary_key) do
    sql =
      "EXISTS (SELECT 1 FROM #{table} AS locked WHERE locked.#{primary_key} = ? FOR UPDATE SKIP LOCKED)"

    # A bare variable name in `expr` is the attribute of that name, so the column to
    # correlate on is handed over as one.
    attribute = Macro.var(primary_key, nil)

    quote do
      require Ash.Expr

      Ash.Expr.expr(fragment(unquote(sql), unquote(attribute)))
    end
  end
end
