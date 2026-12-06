defmodule Firmowid.Core.Changes.SendWelcomeEmail do
  @moduledoc """
  Sends the welcome email to every active admin of the organization and records
  when it went out.

  The variant follows what the company connected by now: KSeF, a bank account
  connected through the bank, both or neither. While the first steps are not done,
  its buttons lead back to them.
  """
  use Ash.Resource.Change

  alias Firmowid.Core
  alias Firmowid.Core.WelcomeEmail
  alias Firmowid.Finances
  alias Firmowid.Ksef
  alias Firmowid.Mailer
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      organization = changeset.data

      scope = %Scope{
        actor: %SystemActor{org_id: organization.id, role: :welcome_mailer},
        tenant: organization.id
      }

      status = %{
        ksef: if(Ksef.connected?(scope), do: :connected, else: :pending),
        bank: if(bank_connected?(scope), do: :connected, else: :pending),
        first_steps?: is_nil(organization.onboarding_completed_at)
      }

      emails =
        %{status: :active, role: :admin}
        |> Core.list_users!(load: [:member], scope: scope)
        |> Enum.map(&WelcomeEmail.build(recipient(&1), status))

      # One batch request: a rejected batch reached no admin, so its retry repeats nothing.
      case Mailer.deliver_many(emails) do
        {:ok, _metadata} ->
          Ash.Changeset.force_change_attribute(
            changeset,
            :welcome_email_sent_at,
            DateTime.utc_now()
          )

        {:error, reason} ->
          Ash.Changeset.add_error(changeset, "welcome email not delivered: #{inspect(reason)}")
      end
    end)
  end

  defp recipient(admin),
    do: %{email: to_string(admin.email), first_name: first_name(admin.member.name), locale: admin.locale}

  # Only an account connected through the bank syncs the transfers the email promises;
  # an account added by hand does not.
  defp bank_connected?(scope) do
    [scope: scope]
    |> Finances.list_bank_accounts!()
    |> Enum.any?(&(not is_nil(&1.institution_id)))
  end

  defp first_name(nil), do: nil
  defp first_name(name), do: name |> String.split() |> List.first()
end
