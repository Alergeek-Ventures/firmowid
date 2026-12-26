defmodule Firmowid.AccountsFixtures do
  @moduledoc """
  Test helpers for creating users and organizations via the Ash Core domain.
  """

  alias Firmowid.Core
  alias Firmowid.Core.Nip
  alias Firmowid.Core.Terms
  alias Firmowid.Core.User

  def unique_user_email, do: "user#{System.unique_integer()}@example.com"
  def valid_user_password, do: "hello world!!"

  @doc "Returns a signed-in account that has no company yet, as one that has just been made."
  @spec user_without_company_fixture() :: User.t()
  def user_without_company_fixture do
    Core.register_with_password!(%{email: unique_user_email(), password: valid_user_password()},
      authorize?: false,
      actor: %{}
    )
  end

  @doc "Returns a valid NIP that no other fixture organization uses."
  @spec unique_nip() :: String.t()
  def unique_nip do
    [:positive]
    |> System.unique_integer()
    |> Integer.to_string()
    |> String.pad_leading(9, "0")
    |> String.slice(-9..-1)
    |> build_valid_nip()
  end

  defp build_valid_nip(first_nine_digits) do
    case Enum.find(0..9, fn control_digit ->
           Nip.valid?(first_nine_digits <> Integer.to_string(control_digit))
         end) do
      nil ->
        first_nine_digits
        |> String.to_integer()
        |> Kernel.+(1)
        |> Integer.to_string()
        |> String.pad_leading(9, "0")
        |> String.slice(-9..-1)
        |> build_valid_nip()

      control_digit ->
        first_nine_digits <> Integer.to_string(control_digit)
    end
  end

  def valid_user_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      email: unique_user_email(),
      password: valid_user_password()
    })
  end

  @doc """
  Creates a user with an organization. Accepts optional attrs:
    - `:email` — defaults to a unique email
    - `:password` — defaults to `valid_user_password/0`
    - `:role` — defaults to `:employee`
    - `:name` — the member's name; defaults to the email for an organization owner
      (creating an organization requires it) and to none otherwise
    - `:organization_id` — when provided, joins that org instead of creating a new one
    - `:plan` — the billing plan of the created organization, granted by hand;
      defaults to the Free plan every new organization starts on
  """
  @spec user_fixture(map()) :: User.t()
  def user_fixture(attrs \\ %{}) do
    email = attrs[:email] || unique_user_email()
    password = attrs[:password] || valid_user_password()

    user =
      Core.register_with_password!(%{email: email, password: password},
        authorize?: false,
        actor: %{}
      )

    role = attrs[:role] || :employee

    user =
      case attrs[:organization_id] do
        nil ->
          # Creating the organization assigns it to the owner as an admin; keep the
          # registered struct, which carries the sign-in token metadata.
          organization =
            Core.create_organization!(
              %{nip: unique_nip(), name: "Test Organization", owner_name: attrs[:name] || email},
              actor: Core.load_member(user)
            )

          if attrs[:plan], do: Ash.Seed.update!(organization, %{billing_plan: attrs[:plan]})

          user

        org_id ->
          Core.join_organization!(user.id, org_id, role, attrs[:name])

          user
      end

    user = Core.load_member(user)

    if user.member.role == role do
      user
    else
      Core.update_member_role!(user.member, %{role: role},
        authorize?: false,
        tenant: user.member.organization_id
      )

      # Reloaded as the app loads the actor: with the member's organization and its plan.
      Core.load_member(user, user.member.organization_id)
    end
  end

  @doc """
  Creates a user with `:admin` role. Forwards all attrs to `user_fixture/1`.
  """
  @spec admin_fixture(map()) :: User.t()
  def admin_fixture(attrs \\ %{}) do
    user_fixture(Map.merge(%{role: :admin}, attrs))
  end

  @doc """
  Creates a user in an existing organization without creating a new one.
  """
  @spec user_in_org_fixture(Ecto.UUID.t(), map()) :: User.t()
  def user_in_org_fixture(organization_id, attrs \\ %{}) do
    user_fixture(Map.put(attrs, :organization_id, organization_id))
  end

  @doc """
  The user as the app loads them from their session (see
  `FirmowidWeb.Infrastructure.UserAuth.load_member/2`): with the claims of the session
  token they registered with, so they count as just signed in.
  """
  @spec with_session_claims(User.t()) :: User.t()
  def with_session_claims(%User{} = user) do
    {:ok, claims} = AshAuthentication.Jwt.peek(user.__metadata__.token)
    Ash.Resource.put_metadata(user, :token_claims, claims)
  end

  @doc """
  The user as the app loads a superuser's session as them: with the session token's
  claims and the `"impersonator_id"` claim a support access entry adds (see
  `Firmowid.Core.impersonator_id/1`).
  """
  @spec impersonated(User.t()) :: User.t()
  def impersonated(%User{} = user) do
    user = with_session_claims(user)

    Ash.Resource.put_metadata(
      user,
      :token_claims,
      Map.put(user.__metadata__.token_claims, "impersonator_id", Ash.UUID.generate())
    )
  end

  @doc """
  The user as the owner of an organization that predates the current legal texts:
  registered under the previous version, or under `accepted` (`nil` for none), so nothing
  accepts the current one for them (see `Firmowid.Core.Terms`).
  """
  @spec without_terms_acceptance(User.t(), String.t() | nil) :: User.t()
  def without_terms_acceptance(%User{} = owner, accepted \\ Terms.previous_version()) do
    Ash.Seed.update!(owner, %{terms_accepted_version: accepted})
  end

  @doc """
  Stands on `date` for the legal texts' effective day until the test ends
  (see `Firmowid.Core.Terms.today/0`), restoring the real day afterwards.
  """
  @spec pin_terms_today(Date.t()) :: :ok
  def pin_terms_today(date) do
    original = Application.get_env(:firmowid, :terms_today)
    Application.put_env(:firmowid, :terms_today, date)

    ExUnit.Callbacks.on_exit(fn ->
      if original,
        do: Application.put_env(:firmowid, :terms_today, original),
        else: Application.delete_env(:firmowid, :terms_today)
    end)
  end

  @doc """
  Intercepts a token from a sent email for use in confirmation / reset-password tests.
  The `fun` receives a URL-building function and should return `{:ok, email}`.
  """
  def extract_user_token(fun) do
    {:ok, captured_email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(captured_email.text_body, "[TOKEN]")
    token
  end
end
