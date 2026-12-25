# Writes who may do what, as Ash's policies declare it, to priv/authorization: one file per
# resource, one line per action (and per field, where a resource has field policies) and actor.
#
#     MIX_ENV=test mix run --no-start scripts/authorization_table.exs [directory]
#
# A line is "action | actor | outcome". The outcome is "allow", "deny" or "if ...", the
# condition that remains once everything known about the actor and the action is filled in:
# it depends on the record, on the arguments or on how the call is made. The actors are made up.
# "anonymous" is a call without an actor and is printed for every action; any other actor is
# printed only where its outcome differs from the anonymous one. "@other-org" is the actor
# calling with the tenant of an organization that is not theirs.
#
# The table reads the declared policies (Ash.Policy.Info.policies/2), in source order, and
# evaluates them here. It does not read the simplified expressions that Ash caches at compile
# time, whose shape depends on the order of compilation.
defmodule AuthorizationTable do
  @moduledoc false
  alias Ash.Policy.Authorizer
  alias Ash.Policy.Check
  alias Ash.Policy.Info, as: Policies
  alias Ash.Query.BooleanExpression
  alias Ash.Query.Call
  alias Ash.Query.Exists
  alias Ash.Query.Not
  alias Ash.Resource.Info
  alias AshAuthentication.Checks.AshAuthenticationInteraction
  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Checks
  alias Firmowid.Core.Member
  alias Firmowid.Core.Organization
  alias Firmowid.Core.ServiceAccount
  alias Firmowid.Core.User
  alias Firmowid.Core.UserRole
  alias Firmowid.SystemActor

  @org "00000000-0000-7000-8000-00000000000a"
  @other_org "00000000-0000-7000-8000-00000000000b"
  @user "00000000-0000-7000-8000-000000000001"
  @member "00000000-0000-7000-8000-000000000002"
  @blob "00000000-0000-7000-8000-000000000003"

  @action_checks [Check.Action, Check.ActionType, Check.PrivateAction]

  # Checks whose answer depends only on the actor, the tenant and the resource, so they are
  # asked. Every other check is printed by name: it looks at the record, the arguments or the
  # call, which the table does not have. A new check is therefore printed until it is added here.
  @decidable [
    Check.Static,
    Check.ActorPresent,
    Check.ActorAbsent,
    Check.ActorAttributeEquals,
    Check.Resource,
    Checks.ActorRole,
    Checks.AtLeastRole,
    Checks.IsSystemActor,
    Checks.PlanIncludes,
    Checks.SystemActorRole,
    AshAuthenticationInteraction,
    AshObanInteraction
  ]

  # Filters built from other resources' policies, which have lines of their own.
  @named_filters [Check.CanRead, Firmowid.Blobs.Checks.CanReadHolder]

  def main(args) do
    directory = List.first(args) || "priv/authorization"
    files = files()
    File.rm_rf!(directory)
    File.mkdir_p!(directory)

    Enum.each(files, fn {name, lines} ->
      File.write!(Path.join(directory, name <> ".txt"), Enum.map(lines, &[&1, "\n"]))
    end)

    lines = files |> Enum.map(fn {_name, lines} -> length(lines) end) |> Enum.sum()
    IO.puts("#{length(files)} resources, #{lines} lines in #{directory}")
  end

  def files do
    resources =
      for domain <- Enum.sort(Application.fetch_env!(:firmowid, :ash_domains)),
          resource <- domain |> Ash.Domain.Info.resources() |> Enum.sort(),
          do: {domain, resource}

    resources
    |> Task.async_stream(
      fn {domain, resource} -> {inspect(resource), lines(domain, resource)} end,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, file} -> file end)
  end

  def lines(domain, resource) do
    head = "(domain) | authorize | #{Ash.Domain.Info.authorize(domain)}"

    [head | action_lines(domain, resource) ++ field_lines(domain, resource)]
  end

  defp action_lines(domain, resource) do
    for action <- Enum.sort_by(Info.actions(resource), &{&1.type, &1.name}),
        line <-
          table(
            "#{action.type} #{action.name}#{reach(resource, action)}",
            resource,
            &decide(domain, resource, action, &1, &2)
          ) do
      line
    end
  end

  defp field_lines(domain, resource) do
    fields =
      resource
      |> Info.fields([:attributes, :aggregates, :calculations])
      |> Enum.map(& &1.name)
      |> Enum.sort()

    for field <- fields,
        [_ | _] = policies <- [Policies.field_policies_for_field(resource, field)],
        line <-
          table("field #{field}", resource, &decide_field(domain, resource, policies, &1, &2)) do
      line
    end
  end

  # An action that leaves its tenant is worth a review whatever its policies say.
  defp reach(resource, action) do
    cond do
      is_nil(Info.multitenancy_strategy(resource)) -> ""
      Map.get(action, :multitenancy, :enforce) != :enforce -> " (tenancy: #{action.multitenancy})"
      Info.multitenancy_global?(resource) -> " (tenancy: global)"
      true -> ""
    end
  end

  defp table(subject, resource, decide) do
    own = Enum.map(actors(), fn {name, actor} -> {name, attempt(decide, actor, @org)} end)

    foreign =
      if Info.multitenancy_strategy(resource),
        do:
          Enum.map(actors(), fn {name, actor} ->
            {name <> "@other-org", attempt(decide, actor, @other_org)}
          end),
        else: []

    [{"anonymous", anonymous} | others] = own

    [{_name, foreign_anonymous} | foreign] =
      foreign ++ if(foreign == [], do: [{"", nil}], else: [])

    rows =
      [{"anonymous", anonymous}] ++
        Enum.reject(others, fn {_name, outcome} -> outcome == anonymous end) ++
        Enum.reject(foreign, fn {_name, outcome} -> outcome == foreign_anonymous end)

    Enum.map(rows, fn {name, outcome} -> "#{subject} | #{name} | #{render(outcome)}" end)
  end

  # A check that raises for an actor refuses the call too, but not on purpose.
  defp attempt(decide, actor, tenant) do
    decide.(actor, tenant)
  rescue
    error ->
      {:raises, error |> Exception.message() |> String.replace(~r/\s+/, " ") |> String.slice(0, 160)}
  end

  def actors do
    case Process.get(:actors) do
      nil -> tap(build_actors(), &Process.put(:actors, &1))
      actors -> actors
    end
  end

  # The first one is the anonymous call. {:calling, check} is a call that the library itself
  # makes: the check that recognizes it passes.
  defp build_actors do
    [{"anonymous", nil}, {"user without a member", user(nil)}] ++
      Enum.map(UserRole.roles(), &{to_string(&1), user(&1)}) ++
      [
        {"admin on the free plan", user(:admin, :free)},
        {"superuser", %{user(nil) | system_role: :superuser}}
      ] ++
      Enum.map(
        UserRole.roles(),
        &{"api key of #{&1}", struct(ServiceAccount, id: @user, organization_id: @org, role: &1)}
      ) ++
      [
        {"oban trigger", {:calling, AshObanInteraction}},
        {"sign-in", {:calling, AshAuthenticationInteraction}}
      ] ++
      Enum.map(system_roles(), fn role ->
        {"system #{role}", %SystemActor{role: role, org_id: @org, user_id: @user, blob_id: @blob}}
      end)
  end

  defp user(role, plan \\ :firma) do
    organization = struct(Organization, id: @org, billing_plan: plan)

    member =
      if role,
        do:
          struct(Member,
            id: @member,
            user_id: @user,
            organization_id: @org,
            organization: organization,
            role: role
          )

    struct(User, id: @user, system_role: :user, member: member)
  end

  # The roles of the actor's type; the policies cannot name them all, a role may appear in none.
  defp system_roles do
    {:ok, types} = Code.Typespec.fetch_types(SystemActor)

    {:type, {:role, {:type, _, :union, roles}, []}} =
      Enum.find(types, &match?({:type, {:role, _, _}}, &1))

    roles |> Enum.map(fn {:atom, _, role} -> role end) |> Enum.sort()
  end

  def decide(domain, resource, action, actor, tenant) do
    if Authorizer in Info.authorizers(resource) do
      domain
      |> Policies.policies(resource)
      |> fold(authorizer(domain, resource, action, actor, tenant), [])
    else
      {:check, "no authorizer: allow"}
    end
  end

  defp decide_field(domain, resource, policies, actor, tenant) do
    action =
      resource |> Info.actions() |> Enum.sort_by(& &1.name) |> Enum.find(&(&1.type == :read))

    # A field is read through every action, so checks on the action stay in the condition.
    if action,
      do: fold(policies, authorizer(domain, resource, action, actor, tenant), @action_checks),
      else: {:check, "no read action"}
  end

  # As in Ash.Policy.Policy.fold_policies/2: every policy whose condition holds must pass, at
  # least one must apply, and a bypass that passes skips the policies after it.
  defp fold(policies, authorizer, named) do
    {applies, passes} =
      List.foldr(policies, {false, true}, fn policy, {applies, passes} ->
        condition =
          policy.condition |> List.wrap() |> Enum.map(&check(&1, authorizer, named)) |> all()

        complete = all([condition, chain(policy.policies, authorizer, named)])

        if policy.bypass?,
          do: {any([complete, applies]), any([complete, passes])},
          else: {any([condition, applies]), all([any([negate(condition), complete]), passes])}
      end)

    all([applies, passes])
  end

  # The first check that decides wins; a policy in which none does fails.
  defp chain(checks, authorizer, named) do
    checks
    |> List.wrap()
    |> List.foldr(false, fn check, rest ->
      result = check({check.check_module, check.check_opts}, authorizer, named)

      case check.type do
        :authorize_if -> any([result, rest])
        :authorize_unless -> any([negate(result), rest])
        :forbid_if -> all([negate(result), rest])
        :forbid_unless -> all([result, rest])
      end
    end)
  end

  defp check(module, authorizer, named) when is_atom(module), do: check({module, []}, authorizer, named)

  defp check({module, opts}, authorizer, named) do
    Code.ensure_loaded!(module)
    opts = Keyword.drop(opts, [:access_type, :ash_field_policy?])

    cond do
      module in named or module in @named_filters -> {:check, name(module, opts)}
      module in @action_checks or module in @decidable -> ask(module, opts, authorizer)
      function_exported?(module, :filter, 3) -> filter(module, opts, authorizer)
      true -> {:check, name(module, opts)}
    end
  end

  defp ask(module, _opts, %{actor: {:calling, module}}), do: true

  defp ask(module, opts, %{actor: {:calling, _}} = authorizer), do: ask(module, opts, %{authorizer | actor: nil})

  defp ask(module, opts, authorizer) do
    {:ok, result} = Check.strict_check(module, authorizer.actor, authorizer, opts)
    result
  end

  defp filter(module, opts, %{actor: {:calling, _}} = authorizer), do: filter(module, opts, %{authorizer | actor: nil})

  defp filter(module, opts, %{actor: actor} = authorizer) do
    expression =
      module.filter(actor, authorizer, Keyword.put_new(opts, :resource, authorizer.resource))

    if is_nil(actor) and Ash.Expr.template_references_actor?(expression) do
      false
    else
      case value(expression, actor) do
        {:ok, result} -> result == true
        :never -> false
        :unknown -> {:check, text(expression)}
      end
    end
  end

  # What an expression is worth when only the actor is known, with SQL's three-valued logic:
  # {:ok, value}, :never (false or nil, depending on the record) or :unknown.
  defp value(%BooleanExpression{op: op, left: left, right: right}, actor) do
    case {op, value(left, actor), value(right, actor)} do
      {:and, {:ok, false}, _} ->
        {:ok, false}

      {:and, _, {:ok, false}} ->
        {:ok, false}

      {:and, {:ok, true}, right} ->
        right

      {:and, left, {:ok, true}} ->
        left

      {:and, left, right} when left in [{:ok, nil}, :never] or right in [{:ok, nil}, :never] ->
        :never

      {:or, {:ok, true}, _} ->
        {:ok, true}

      {:or, _, {:ok, true}} ->
        {:ok, true}

      {:or, {:ok, false}, right} ->
        right

      {:or, left, {:ok, false}} ->
        left

      {:or, left, right} when left in [{:ok, nil}, :never] and right in [{:ok, nil}, :never] ->
        :never

      _ ->
        :unknown
    end
  end

  defp value(%Not{expression: expression}, actor) do
    case value(expression, actor) do
      {:ok, nil} -> {:ok, nil}
      {:ok, result} when is_boolean(result) -> {:ok, not result}
      _ -> :unknown
    end
  end

  defp value(%Exists{expr: expression}, actor) do
    case value(expression, actor) do
      result when result in [{:ok, nil}, {:ok, false}, :never] -> {:ok, false}
      _ -> :unknown
    end
  end

  defp value(%Call{name: :not, args: [argument]}, actor), do: value(%Not{expression: argument}, actor)

  defp value(%Call{name: :is_nil, args: [argument]}, actor) do
    case value(argument, actor) do
      {:ok, result} -> {:ok, is_nil(result)}
      _ -> :unknown
    end
  end

  defp value(%Call{name: name, args: [left, right]}, actor) when name in [:==, :!=, :in] do
    case {value(left, actor), value(right, actor)} do
      {{:ok, nil}, _} -> {:ok, nil}
      {_, {:ok, nil}} -> {:ok, nil}
      {{:ok, left}, {:ok, right}} when name == :== -> {:ok, left == right}
      {{:ok, left}, {:ok, right}} when name == :!= -> {:ok, left != right}
      {{:ok, left}, {:ok, right}} when is_list(right) -> {:ok, left in right}
      _ -> :unknown
    end
  end

  # The metadata carries the claims of a session, which a made-up actor does not have.
  defp value({:_actor, path}, actor) do
    path = List.wrap(path)
    if hd(path) == :__metadata__, do: :unknown, else: actor_value(actor, path)
  end

  # A keyword list is a filter on the attributes it names.
  defp value([{key, _} | _] = filter, actor) when is_atom(key) do
    if Enum.any?(filter, fn {_key, wanted} -> value(wanted, actor) == {:ok, nil} end),
      do: {:ok, false},
      else: :unknown
  end

  defp value(literal, _actor) when is_atom(literal) or is_binary(literal) or is_number(literal), do: {:ok, literal}

  # ── Formulas: true, false, {:check, text}, {:not, f}, {:all, [f]}, {:any, [f]} ──
  # Operands are flattened, unique and sorted, so the order in which policies are written shows
  # only where it changes the outcome.
  defp value(list, _actor) when is_list(list),
    do: if(Enum.all?(list, &(is_atom(&1) or is_binary(&1) or is_number(&1))), do: {:ok, list}, else: :unknown)

  defp value(_other, _actor), do: :unknown

  defp actor_value(value, []), do: {:ok, value}
  defp actor_value(%Ash.NotLoaded{}, _path), do: :unknown
  defp actor_value(%{} = map, [key | path]), do: actor_value(Map.get(map, key), path)
  defp actor_value(nil, _path), do: {:ok, nil}
  defp actor_value(_value, _path), do: :unknown

  def authorizer(domain, resource, action, actor, tenant) do
    tenant = if Info.multitenancy_strategy(resource), do: tenant
    {key, subject} = subject(resource, action)
    subject = %{subject | action: action, domain: domain, tenant: tenant, to_tenant: tenant}

    Map.put(
      %Authorizer{
        actor: actor,
        resource: resource,
        action: action,
        domain: domain,
        subject: subject
      },
      key,
      subject
    )
  end

  defp subject(resource, %{type: :read}), do: {:query, Ash.Query.new(resource)}

  defp subject(resource, %{type: :action}), do: {:action_input, %Ash.ActionInput{resource: resource}}

  defp subject(resource, %{type: :create}), do: {:changeset, Ash.Changeset.new(resource)}

  defp subject(resource, %{type: type}), do: {:changeset, %{Ash.Changeset.new(struct(resource)) | action_type: type}}

  defp all(formulas), do: combine(:all, formulas, true)
  defp any(formulas), do: combine(:any, formulas, false)

  defp combine(kind, formulas, neutral) do
    operands =
      formulas
      |> Enum.flat_map(fn
        {^kind, operands} -> operands
        formula -> [formula]
      end)
      |> Enum.reject(&(&1 == neutral))
      |> Enum.uniq()
      |> Enum.sort_by(&render/1)

    cond do
      (not neutral) in operands -> not neutral
      Enum.any?(operands, &(negate(&1) in operands)) -> not neutral
      operands == [] -> neutral
      match?([_], operands) -> hd(operands)
      true -> {kind, operands}
    end
  end

  defp negate(value) when is_boolean(value), do: not value
  defp negate({:not, formula}), do: formula
  defp negate({:all, formulas}), do: formulas |> Enum.map(&negate/1) |> any()
  defp negate({:any, formulas}), do: formulas |> Enum.map(&negate/1) |> all()
  defp negate(formula), do: {:not, formula}

  def render(true), do: "allow"
  def render(false), do: "deny"
  def render({:check, "no authorizer: allow"}), do: "allow (the resource has no authorizer)"
  def render({:raises, message}), do: "raises " <> message
  def render(formula), do: "if " <> formula(formula)

  defp formula(value) when is_boolean(value), do: to_string(value)
  defp formula({:check, text}), do: text
  defp formula({:not, formula}), do: "NOT " <> operand(formula)
  defp formula({:all, formulas}), do: Enum.map_join(formulas, " AND ", &operand/1)
  defp formula({:any, formulas}), do: Enum.map_join(formulas, " OR ", &operand/1)

  defp operand({kind, _} = formula) when kind in [:all, :any], do: "(" <> formula(formula) <> ")"
  defp operand(formula), do: formula(formula)

  defp name(module, []), do: module |> Module.split() |> List.last()
  defp name(module, opts), do: name(module, []) <> text(opts)

  defp text(term) do
    term
    |> inspect(
      limit: :infinity,
      printable_limit: :infinity,
      width: :infinity,
      custom_options: [sort_maps: true]
    )
    |> String.replace(~r/\{:_(actor|arg|context|atomic_ref), ([^{}]*)\}/, "^\\1(\\2)")
    # The number of an anonymous function changes with the code around it.
    |> String.replace(~r/#Function<[^ ]* in /, "#Function<")
    |> String.replace(~r/\s+/, " ")
    |> then(&"{#{&1}}")
  end
end

AuthorizationTable.main(System.argv())
