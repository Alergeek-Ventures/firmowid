defmodule Firmowid.Core.Services.CompanyLookupRateLimiter do
  @moduledoc """
  Counts the company look-ups of the sign-up flow per visitor address, so that anonymous
  visitors cannot use up the VAT white list's daily quota that every organization shares (see
  `Firmowid.Core.Services.RegisterRateLimiter`), and the payee checks per organization, so that one
  company's AI client cannot use up the quota of the others. The count lives in memory: a restart starts it
  from zero. The app runs on a single node, so one table holds every count.
  """
  use Hammer, backend: :ets
end
