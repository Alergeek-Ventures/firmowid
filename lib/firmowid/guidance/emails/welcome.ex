defmodule Firmowid.Guidance.Emails.Welcome do
  @moduledoc """
  The welcome email (`Firmowid.Core.WelcomeEmail`) to the admins of a new organization, an
  hour after it was created (the organization's `:create` queues it), worded for what they
  connected by then: KSeF, a bank account connected through the bank, both or neither.
  While the first steps are not done, its buttons lead back to them.
  """
  @behaviour Firmowid.Guidance.Email

  alias Firmowid.Core.WelcomeEmail
  alias Firmowid.Finances
  alias Firmowid.Ksef

  @impl true
  def key, do: :welcome

  @impl true
  def audience, do: :admin

  @impl true
  def content(%{organization: organization, scope: scope}) do
    ksef = if Ksef.connected?(scope), do: :connected, else: :pending
    bank = if bank_connected?(scope), do: :connected, else: :pending

    {:ok,
     %{
       variant: variant(ksef, bank),
       ksef: ksef,
       bank: bank,
       first_steps?: is_nil(organization.onboarding_completed_at)
     }}
  end

  @impl true
  def build(recipient, content), do: WelcomeEmail.build(recipient, content)

  defp variant(:pending, :pending), do: :nothing_connected
  defp variant(:connected, :pending), do: :ksef_connected
  defp variant(:pending, :connected), do: :bank_connected
  defp variant(:connected, :connected), do: :all_connected

  # Only an account connected through the bank syncs the transfers the email promises;
  # an account added by hand does not.
  defp bank_connected?(scope) do
    [scope: scope]
    |> Finances.list_bank_accounts!()
    |> Enum.any?(&(not is_nil(&1.institution_id)))
  end
end
