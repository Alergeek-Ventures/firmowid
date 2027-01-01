defmodule Firmowid.AuthorizationGoldenTest do
  @moduledoc """
  Who may run each action and read each protected field, kept in `fixtures/authorization.txt` so
  that access given to someone by mistake shows in review: the tests of single policies do not
  notice all of it. See `Firmowid.Test.Support.Golden`.

  A line lists the callers that get "all" and those that get "some": only the records a filter
  lets through, or only when the record, the arguments or another detail of the call allows it.
  A caller that is not listed is refused. "some" is not a promise: an anonymous caller counts
  there when the filter compares a record with the caller. A change inside a filter or a check
  does not change the line. A field's line says what its policy adds for a record the caller can
  already read.

  The callers act in one organization, except `admin_elsewhere`, who is an admin of another one;
  `owner` is an admin to whom the organization belongs, and `owner_impersonated` a superuser who
  works in that owner's session. What the system does itself is left out:
  system actors, background jobs, signals and the sign-in flow.
  """
  use ExUnit.Case, async: true

  import Crux.Expression, only: [b: 1]
  import Firmowid.Test.Support.Golden

  alias Ash.Policy.Authorizer
  alias Ash.Policy.Check
  alias Ash.Policy.Info, as: PolicyInfo
  alias Ash.Policy.Policy
  alias Ash.Resource.Info
  alias Crux.Expression
  alias Crux.Formula
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Core.Organization
  alias Firmowid.Core.ServiceAccount
  alias Firmowid.Core.User
  alias Firmowid.Core.UserRole

  # Checks that read the arguments, the changes, the parent record or the session, which the calls
  # here do not have: their answer would say nothing about a real call.
  @checks_of_the_call [
    Check.AccessingFrom,
    Check.ChangingAttributes,
    Check.RelatingToActor,
    Firmowid.Checks.CreatingForActorMember,
    Firmowid.Checks.RecentSignIn,
    Firmowid.Timetracker.Checks.HoursRecordNotSubmitted
  ]

  @organization_id "00000000-0000-7000-8000-00000000000a"
  @other_organization_id "00000000-0000-7000-8000-00000000000b"
  @user_id "00000000-0000-7000-8000-000000000001"
  @member_id "00000000-0000-7000-8000-000000000002"

  test "nobody gains or loses access unnoticed" do
    resources =
      for domain <- Application.fetch_env!(:firmowid, :ash_domains),
          resource <- Ash.Domain.Info.resources(domain),
          not Info.embedded?(resource) do
        {inspect(resource), action_lines(domain, resource) ++ field_lines(domain, resource)}
      end

    resources
    |> Enum.sort()
    |> assert_golden(Path.join(__DIR__, "fixtures/authorization.txt"))
  end

  defp action_lines(domain, resource) do
    policy = domain |> PolicyInfo.policies(resource) |> Policy.expression(%{resource: resource})

    for action <- Enum.sort_by(Info.actions(resource), &{&1.type, &1.name}) do
      line("#{action.type} #{action.name}", &access(policy, domain, resource, action, &1, &2))
    end
  end

  defp field_lines(domain, resource) do
    for field <- resource |> Authorizer.protected_fields() |> Enum.sort() do
      policy =
        resource
        |> PolicyInfo.field_policies_for_field(field)
        |> Policy.expression(%{resource: resource})

      read = Info.primary_action!(resource, :read)

      line("field #{field}", &access(policy, domain, resource, read, &1, &2))
    end
  end

  # Replaces every check Ash can answer for this caller with the answer. The checks left stay
  # open: access is complete when no answer to them refuses the call, and partial when one allows it.
  defp access(policy, domain, resource, action, actor, tenant) do
    {kind, subject} = subject(resource, action, tenant)

    authorizer =
      actor
      |> Authorizer.initial_state(resource, action, domain)
      |> Map.merge(%{kind => subject, subject: subject, context: subject.context})

    expression =
      Expression.postwalk(policy, fn
        {module, opts} = check when is_atom(module) and is_list(opts) -> answer(check, authorizer)
        expression -> expression
      end)

    cond do
      not possible?(expression) -> :none
      not possible?(b(not expression)) -> :all
      true -> :some
    end
  end

  defp answer({module, opts} = check, authorizer) do
    if module in @checks_of_the_call or Ash.Expr.template_references_argument?(opts[:expr]) do
      check
    else
      {:ok, answer} = Check.strict_check(module, authorizer.actor, authorizer, opts)
      if answer == :unknown, do: check, else: answer
    end
  end

  defp possible?(expression), do: expression |> Expression.simplify() |> Formula.from_expression() |> Crux.satisfiable?()

  defp line(name, access) do
    callers =
      Enum.group_by(
        callers(),
        fn {_name, actor, tenant} -> access.(actor, tenant) end,
        &elem(&1, 0)
      )

    groups =
      for kind <- [:all, :some], names = callers[kind], do: "#{kind}: #{Enum.join(names, ", ")}"

    Enum.join([name | if(groups == [], do: ["nobody"], else: groups)], " | ")
  end

  # Each caller with the organization it acts in.
  defp callers do
    roles = Enum.map(UserRole.roles(), &{to_string(&1), user(&1), @organization_id})

    service_account =
      ServiceAccount
      |> struct(id: @user_id, organization_id: @organization_id, role: :admin)
      |> Ash.Resource.set_metadata(%{using_api_key?: true})

    [{"anonymous", nil, @organization_id}, {"no_company", user(nil), @organization_id}] ++
      roles ++
      [
        {"owner", user(:admin, owner_id: @user_id), @organization_id},
        {"owner_impersonated", Core.mark_impersonated(user(:admin, owner_id: @user_id)), @organization_id},
        {"admin_on_free_plan", user(:admin, billing_plan: :free), @organization_id},
        {"admin_company_key", service_account, @organization_id},
        {"admin_elsewhere", user(:admin), @other_organization_id},
        {"superuser", %{user(nil) | system_role: :superuser}, @organization_id}
      ]
  end

  defp user(role, organization \\ [])
  defp user(nil, _organization), do: struct(User, id: @user_id, system_role: :user, member: nil)

  defp user(role, organization) do
    organization = Keyword.merge([id: @organization_id, billing_plan: :firma], organization)

    member =
      struct(Member,
        id: @member_id,
        user_id: @user_id,
        organization_id: @organization_id,
        organization: struct(Organization, organization),
        role: role
      )

    %{user(nil) | member: member}
  end

  # What a call carries before its arguments and its record are known.
  defp subject(resource, %{type: :read} = action, tenant) do
    # Ash then answers a filter that the caller alone decides instead of leaving it to the query.
    context = %{private: %{pre_flight_authorization?: true}}

    query =
      resource
      |> Ash.Query.new()
      |> Ash.Query.set_tenant(tenant)
      |> Ash.Query.set_context(context)

    {:query, %{query | action: action}}
  end

  defp subject(resource, %{type: :action} = action, tenant),
    do:
      {:action_input, resource |> Ash.ActionInput.new() |> Ash.ActionInput.set_tenant(tenant) |> Map.put(:action, action)}

  defp subject(resource, action, tenant) do
    data = if action.type == :create, do: resource, else: struct(resource)
    changeset = data |> Ash.Changeset.new() |> Ash.Changeset.set_tenant(tenant)

    {:changeset, %{changeset | action: action, action_type: action.type}}
  end
end
