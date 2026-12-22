defmodule FirmowidWeb.Onboarding.Utilities.AccountCheck do
  @moduledoc """
  Whether the e-mail address a visitor of the sign-up flow typed already has an account, so the
  account screen can offer the password instead of a code.

  This tells anyone who asks which addresses have an account; the product accepts that, and
  limits it: every question counts against the visitor's address, with a limit of its own next
  to the one of the company look-up. Over it nothing is said, as if the address were free.
  """

  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.SystemActor
  alias FirmowidWeb.Onboarding.Utilities.CodeRequest

  # A person typing or correcting an address is far below this, a script is not.
  @checks_per_hour 20

  @doc """
  Whether `email`, when it is written as an address, has an account. `address` is the visitor's
  network address, whose limit the question counts against.
  """
  @spec registered?(String.t(), String.t() | nil) :: boolean()
  def registered?(email, address) do
    email = String.trim(email)

    CodeRequest.address?(email) and allowed?("email_account:#{address}") and ask(email)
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
