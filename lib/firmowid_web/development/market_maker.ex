defmodule FirmowidWeb.Development.MarketMaker do
  @moduledoc """
  Prices the bets on one yes/no question for the forecast market prototype.

  It is the logarithmic market scoring rule (LMSR) with b = 100 / ln 2. The whole state is the
  chance of "yes", which starts at 0.5. Every bet moves it, and the market maker, who takes the
  other side of all bets, loses at most 100 tokens however many are placed.
  """

  @max_loss 100

  @doc """
  Bets `tokens` on a side at the current `chance` of "yes", between 0 and 1 exclusive. Returns the new chance and the payout,
  which is due only if that side wins and includes the tokens staked.
  """
  @spec bet(float(), :yes | :no, pos_integer()) :: {float(), float()}
  def bet(chance, :yes, tokens) do
    new_chance = 1 - (1 - chance) * :math.pow(2, -tokens / @max_loss)
    {new_chance, tokens + @max_loss * :math.log2(new_chance / chance)}
  end

  def bet(chance, :no, tokens) do
    {new_chance, payout} = bet(1 - chance, :yes, tokens)
    {1 - new_chance, payout}
  end
end
