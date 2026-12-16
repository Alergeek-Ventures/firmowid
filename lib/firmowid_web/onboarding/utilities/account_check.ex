defmodule FirmowidWeb.Onboarding.Utilities.AccountCheck do
  @moduledoc """
  Whether the e-mail address a visitor of the sign-up flow typed already has an account, so the
  step can refuse it.

  This tells anyone who asks which addresses have an account; the product accepts that, and
  limits it: every question counts against the visitor's address, with limits of their own next
  to the one of the company look-up, one for the check while typing and one for the check before
  saving. Over the first one nothing is said, as if the address were free; over the second the
  step is refused without an answer about the address.
  """

  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.SystemActor

  @email_format ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/

  # A person typing or correcting an address is far below this, a script is not.
  @checks_per_hour 20

  @doc """
  Whether `email`, when it is written as an address, has an account. `address` is the visitor's
  network address, whose limit the question counts against.
  """
  @spec registered?(String.t(), String.t() | nil) :: boolean()
  def registered?(email, address) do
    email = String.trim(email)

    Regex.match?(@email_format, email) and allowed?("email_account:#{address}") and ask(email)
  end

  @doc """
  The check before the step saves: `:registered` or `:free`, or `:limited` when the visitor's
  address asked too often, which says nothing about the address.
  """
  @spec before_save(String.t(), String.t() | nil) :: :free | :registered | :limited
  def before_save(email, address) do
    email = String.trim(email)

    cond do
      not Regex.match?(@email_format, email) -> :free
      not allowed?("email_account_save:#{address}") -> :limited
      ask(email) -> :registered
      true -> :free
    end
  end

  defp allowed?(key) do
    match?(
      {:allow, _count},
      CompanyLookupRateLimiter.hit(key, to_timeout(hour: 1), @checks_per_hour)
    )
  end

  defp ask(email) do
    Core.email_registered?(email, actor: %SystemActor{org_id: nil, role: :account_lookup})
  end
end
