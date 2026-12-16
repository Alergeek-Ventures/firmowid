defmodule FirmowidWeb.Onboarding.Utilities.Registry do
  @moduledoc """
  What the public registers and Firmowid itself know about a NIP typed by a visitor of the
  sign-up flow, who has no account.

  The look-up of `Firmowid.Core.RegisteredCompany` is an action of someone who is signed in; the
  visitor is anonymous, so the question here is asked as the `:company_lookup` system actor, whose
  policies allow the registers' public data. A company may be set up in Firmowid more than once, so
  whether the NIP already has one is not asked.
  """

  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Degradation
  alias Firmowid.SystemActor

  # The registers answer in a few seconds; a visitor must not wait on one that does not.
  @timeout to_timeout(second: 10)

  # Each visitor address may ask the registers this often: a person typing a few NIPs is far
  # below it, a script is not.
  @lookups_per_hour 20

  @type outcome ::
          {:found, map()}
          | :not_found
          | :unavailable

  @doc """
  Finds the company of a valid `nip` (ten digits) in the registers. Every question counts against
  the visitor's limit.
  """
  @spec find(String.t(), String.t() | nil) :: outcome()
  def find(nip, address \\ nil) do
    actor = %SystemActor{org_id: nil, role: :company_lookup}

    case CompanyLookupRateLimiter.hit(
           "look_up:#{address}",
           to_timeout(hour: 1),
           @lookups_per_hour
         ) do
      {:allow, _count} -> look_up(nip, actor)
      # Over the limit the register counts as not answering: the visitor fills the company in by hand.
      {:deny, _retry_after} -> :unavailable
    end
  end

  defp look_up(nip, actor) do
    task = Task.async(fn -> Core.look_up_company(nip, actor: actor) end)

    case Task.yield(task, @timeout) || Task.shutdown(task) do
      {:ok, {:ok, nil}} -> :not_found
      {:ok, {:ok, company}} -> {:found, company}
      {:ok, {:error, error}} -> unavailable(error)
      _timeout -> unavailable(:timeout)
    end
  end

  defp unavailable(reason) do
    Degradation.report(reason, :company_lookup)
    :unavailable
  end
end
