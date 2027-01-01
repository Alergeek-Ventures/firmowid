defmodule Firmowid.Core.Changes.CleanupOldAvatarBlobTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures

  alias Ash.Error.Invalid
  alias Firmowid.Blobs
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Scope

  describe "cleanup_old_avatar_blob" do
    test "replacing an employee avatar preserves another member's reference to the same blob" do
      user = user_fixture(%{role: :employee})
      other = user_in_org_fixture(user.member.organization_id, %{role: :employee})
      scope = %Scope{actor: user, tenant: user.member.organization_id}
      other_scope = %Scope{actor: other, tenant: other.member.organization_id}
      image = File.read!("priv/static/images/favicon.png")
      shared_blob = create_blob!(scope, image, "shared-avatar.png", "image/png")

      assert {:ok, member} =
               Core.update_member_avatar(user.member, %{avatar_blob_id: shared_blob.id}, scope: scope)

      assert {:ok, _other_member} =
               Core.update_member_avatar(other.member, %{avatar_blob_id: shared_blob.id}, scope: other_scope)

      replacement = create_blob!(scope, "replacement avatar", "replacement.txt")

      assert {:ok, _member} = update_avatar_without_copies(member, replacement, scope)

      assert [%{avatar_blob_id: avatar_blob_id}] = Member.list!(scope: other_scope)
      assert avatar_blob_id == shared_blob.id
      assert Blobs.get_blob!(shared_blob.id, scope: other_scope).id == shared_blob.id
    end

    test "non-admin replace avatar and destroys the previous unreferenced blob" do
      # Explicit non-admin: admins bypass Blob.destroy and would not catch this.
      user = user_fixture(%{role: :employee})
      scope = %Scope{actor: user, tenant: user.member.organization_id}

      first_blob = create_blob!(scope, "first avatar", "avatar-1.txt")

      assert {:ok, member} = update_avatar_without_copies(user.member, first_blob, scope)

      assert member.avatar_blob_id == first_blob.id

      second_blob = create_blob!(scope, "second avatar", "avatar-2.txt")

      assert {:ok, updated_member} = update_avatar_without_copies(member, second_blob, scope)

      assert updated_member.avatar_blob_id == second_blob.id

      assert_raise Invalid, fn ->
        Blobs.get_blob!(first_blob.id, scope: scope)
      end

      assert Blobs.get_blob!(second_blob.id, scope: scope).id == second_blob.id
    end
  end

  test "an organization takes only its own file as its logo" do
    admin = admin_fixture()
    other = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}
    other_scope = %Scope{actor: other, tenant: other.member.organization_id}
    organization = Core.get_organization!(scope.tenant, scope: scope)
    image = File.read!("priv/static/images/favicon.png")
    own = create_blob!(scope, image, "logo.png", "image/png")
    foreign = create_blob!(other_scope, image, "logo.png", "image/png")

    assert {:error, %Invalid{errors: [%{field: :avatar_blob_id}]}} =
             Core.update_organization_avatar(organization, %{avatar_blob_id: foreign.id}, scope: scope)

    # A superuser may change any organization, whichever one they are in.
    superuser = %{scope | actor: %{admin | system_role: :superuser}}
    other_organization = Core.get_organization!(other_scope.tenant, scope: other_scope)

    assert {:error, %Invalid{errors: [%{field: :avatar_blob_id}]}} =
             Core.update_organization_avatar(other_organization, %{avatar_blob_id: own.id}, scope: superuser)

    assert {:ok, %{avatar_blob_id: avatar_blob_id}} =
             Core.update_organization_avatar(organization, %{avatar_blob_id: own.id}, scope: scope)

    assert avatar_blob_id == own.id
  end

  # A text file has no picture copies to make, so the copies job is not run.
  defp update_avatar_without_copies(member, blob, scope) do
    Oban.Testing.with_testing_mode(:manual, fn ->
      Core.update_member_avatar(member, %{avatar_blob_id: blob.id}, scope: scope)
    end)
  end

  defp create_blob!(scope, content, filename, content_type \\ "text/plain") do
    {:ok, path} = Briefly.create()
    File.write!(path, content)

    assert {:ok, blob} = Blobs.create_blob(path, content_type, filename, scope: scope)
    blob
  end
end
