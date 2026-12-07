defmodule FirmowidWeb.Management.Views.ProjectForm do
  @moduledoc false
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.Project

  on_mount {FirmowidWeb.Infrastructure.Hooks.RequireAdmin, :default}

  @impl true
  def mount(_params, _session, %{assigns: %{live_action: :new}} = socket) do
    scope = socket.assigns.ash_scope

    form =
      Project
      |> AshPhoenix.Form.for_create(:create, scope: scope, as: "project")
      |> to_form()

    {:ok, assign_form_view(socket, nil, form)}
  end

  def mount(%{"id" => id}, _session, %{assigns: %{live_action: :edit}} = socket) do
    scope = socket.assigns.ash_scope

    case Project.get(id, scope: scope, not_found_error?: false) do
      {:ok, nil} ->
        {:ok, push_navigate(socket, to: ~p"/zarzadzanie/projekty")}

      {:ok, project} ->
        form =
          project
          |> AshPhoenix.Form.for_update(:update, scope: scope, as: "project")
          |> to_form()

        {:ok, assign_form_view(socket, project, form)}
    end
  end

  @impl true
  def handle_event("validate", %{"project" => params}, socket) do
    form =
      socket.assigns.form
      |> AshPhoenix.Form.validate(params)
      |> to_form()

    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("save", %{"project" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form,
           params:
             project_params(
               params,
               socket.assigns.project_users,
               socket.assigns.detached_member_ids
             )
         ) do
      {:ok, project} ->
        {:noreply, push_navigate(socket, to: ~p"/zarzadzanie/projekty/#{project.id}")}

      {:error, form} ->
        {:noreply, assign(socket, :form, to_form(form))}
    end
  end

  def handle_event("add_user", %{"user_id" => user_id}, socket) do
    case Enum.find(socket.assigns.available_users, &(&1.id == user_id)) do
      nil ->
        {:noreply, socket}

      user ->
        project_users = [
          %{user: user, removed_from_project: false} | socket.assigns.project_users
        ]

        {:noreply, assign_edit_users(socket, project_users)}
    end
  end

  def handle_event("remove_user", %{"user_id" => user_id}, socket) do
    project_users =
      Enum.map(socket.assigns.project_users, fn entry ->
        case entry.user.id do
          ^user_id -> %{entry | removed_from_project: true}
          _ -> entry
        end
      end)

    {:noreply, assign_edit_users(socket, project_users)}
  end

  def handle_event("restore_user", %{"user_id" => user_id}, socket) do
    project_users =
      Enum.map(socket.assigns.project_users, fn entry ->
        case entry.user.id do
          ^user_id -> %{entry | removed_from_project: false}
          _ -> entry
        end
      end)

    {:noreply, assign_edit_users(socket, project_users)}
  end

  defp assign_form_view(socket, project, form) do
    scope = socket.assigns.ash_scope

    # Detached members have no account to manage here, so they are not offered;
    # their rows are still submitted back to keep them in the project.
    {detached_member_ids, members_with_user} =
      case project do
        nil -> {[], []}
        project -> Enum.split_with(project.members, &is_nil(&1.user_id))
      end

    detached_member_ids = Enum.map(detached_member_ids, & &1.id)

    project_users =
      case project do
        nil ->
          []

        project ->
          # Current members from the loaded relationship
          member_ids = MapSet.new(members_with_user, & &1.user_id)

          # Users with sessions for this project (may include removed members)
          session_user_ids =
            %{project_id: project.id}
            |> Timetracker.list_sessions!(scope: scope, load: :member)
            |> Enum.map(& &1.member.user_id)
            |> Enum.reject(&is_nil/1)
            |> MapSet.new()

          all_ids = MapSet.union(member_ids, session_user_ids)

          users_by_id = Map.new(members_with_user, &{&1.user_id, %{&1.user | member: &1}})

          all_ids
          |> Enum.map(fn uid ->
            user = resolve_user(uid, users_by_id, scope)

            user_with_avatar =
              Ash.load!(user, [member: [avatar_blob: [:url]]], scope: scope)

            %{user: user_with_avatar, removed_from_project: not MapSet.member?(member_ids, uid)}
          end)
          |> Enum.sort_by(&{&1.removed_from_project, &1.user.member.name, &1.user.email})
      end

    socket
    |> assign(:project, project)
    |> assign(:form, form)
    |> assign(:detached_member_ids, detached_member_ids)
    |> assign(:page_title, if(project, do: gettext("Edit project"), else: gettext("New project")))
    |> assign_edit_users(project_users)
  end

  defp assign_edit_users(socket, project_users) do
    scope = socket.assigns.ash_scope

    available_users =
      scope
      |> list_users_with_projects()
      |> Enum.map(fn user ->
        Ash.load!(user, [member: [avatar_blob: [:url]]], scope: scope)
      end)
      |> Enum.reject(fn user ->
        Enum.any?(project_users, fn %{user: project_user} -> project_user.id == user.id end)
      end)
      |> Enum.sort_by(&{&1.member.name, &1.email})

    socket
    |> assign(:project_users, project_users)
    |> assign(:available_users, available_users)
  end

  defp project_params(params, project_users, detached_member_ids) do
    member_ids =
      project_users
      |> Enum.reject(& &1.removed_from_project)
      |> Enum.map(& &1.user.member.id)
      |> Kernel.++(detached_member_ids)
      |> Enum.uniq()

    params
    |> Map.take(["name"])
    |> Map.put("member_ids", member_ids)
  end

  # Resolve a user by ID: prefer already-loaded project members, fall back to Core.
  defp resolve_user(uid, users_by_id, scope) do
    case Map.get(users_by_id, uid) do
      nil -> Core.get_org_user!(%{id: uid}, scope: scope, load: [:member])
      u -> u
    end
  end

  # User-centric query using Ash Core domain
  defp list_users_with_projects(scope) do
    Core.list_users!(%{status: :active}, scope: scope, load: [:member])
  end
end
