defmodule Firmowid.Vault.ReencryptionTest do
  @moduledoc false
  # The keys are swapped in the one running vault, so no other test may run beside these.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures

  alias Cloak.Ciphers.AES.GCM
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Invoicing.StripeConnection
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.OfflineCertificate
  alias Firmowid.Ksef.Workers.CertificateEnrollmentWorker
  alias Firmowid.Ksef.Workers.SessionWorker
  alias Firmowid.Vault
  alias Firmowid.Vault.Reencryption

  @columns [
    "ksef_credentials.credentials",
    "ksef_offline_certificates.certificate",
    "onboarding_drafts.ksef_credentials",
    "stripe_connections.api_key",
    "stripe_connections.refresh_token"
  ]

  setup do
    config = :sys.get_state(Vault)
    on_exit(fn -> save_config(config) end)

    %{previous: :crypto.strong_rand_bytes(32), new: :crypto.strong_rand_bytes(32)}
  end

  test "neighbouring releases of a key replacement read each other's values", %{
    previous: previous,
    new: new
  } do
    steps = [{previous, []}, {previous, [new]}, {new, [previous]}, {new, []}]

    for {one, other} <- Enum.zip(steps, tl(steps)),
        {writer, reader} <- [{one, other}, {other, one}] do
      use_keys(writer)
      ciphertext = Vault.encrypt!("secret")
      use_keys(reader)
      assert Vault.decrypt!(ciphertext) == "secret"
    end

    # A release from before the decrypt-only keys knows one key under this tag.
    for step <- Enum.take(steps, 2) do
      use_keys(step)

      assert {:ok, "secret"} =
               GCM.decrypt(Vault.encrypt!("secret"), tag: "AES.GCM.V1", key: previous)
    end
  end

  test "moves every value to the new key and changes nothing else", %{
    previous: previous,
    new: new
  } do
    use_keys({previous, []})
    [previous_id] = Vault.key_ids()
    credential = seed_columns!()
    waiting = insert_job!(SessionWorker, %{"refresh_token" => encrypt("refresh")})

    finished =
      CertificateEnrollmentWorker
      |> insert_job!(%{"access_token" => encrypt("access"), "private_key" => encrypt("key")})
      |> Ecto.Changeset.change(state: "completed")
      |> Repo.update!()

    use_keys({new, [previous]})
    [new_id, ^previous_id] = Vault.key_ids()

    counts = Reencryption.count()
    assert %{encrypting_key: ^new_id, decrypt_only_keys: [^previous_id]} = counts
    assert Enum.sort(Map.keys(counts.values)) == Enum.sort(["oban_jobs.args" | @columns])

    for column <- @columns,
        do: assert(counts.values[column] == %{previous_id => 1, new_id => 0, :unreadable => 0})

    assert counts.values["oban_jobs.args"] == %{previous_id => 3, new_id => 0, :unreadable => 0}

    assert %{reencrypted_rows: rows, counts: counts} = Reencryption.run()
    assert rows == @columns |> Map.new(&{&1, 1}) |> Map.put("oban_jobs.args", 2)

    for {_place, count} <- counts.values,
        do: assert(count[previous_id] == 0 and count.unreadable == 0)

    assert %{reencrypted_rows: rows} = Reencryption.run()
    assert rows |> Map.values() |> Enum.sum() == 0

    use_keys({new, []})
    assert %{credentials: "credentials", updated_at: updated_at} = Repo.reload!(credential)
    assert updated_at == credential.updated_at
    assert [%{certificate: "certificate"}] = Repo.all(OfflineCertificate)
    assert [%{ksef_credentials: "draft"}] = Repo.all(OnboardingDraft)
    assert [%{api_key: "api key", refresh_token: "stripe refresh"}] = Repo.all(StripeConnection)

    assert %{"refresh_token" => "refresh", "organization_id" => "org"} = decrypted_args(waiting)
    assert %{"access_token" => "access", "private_key" => "key"} = decrypted_args(finished)
  end

  test "leaves and counts what no key opens", %{previous: previous, new: new} do
    use_keys({:crypto.strong_rand_bytes(32), []})
    lost = Vault.encrypt!("lost")
    seed_columns!()
    lost_columns = stored_columns()

    use_keys({previous, []})

    job =
      insert_job!(SessionWorker, %{
        "access_token" => encrypt("kept"),
        "private_key" => Base.encode64(lost)
      })

    use_keys({new, [previous]})
    [new_id, previous_id] = Vault.key_ids()

    # Cloak itself answers `{:ok, :error}` for a wrong key.
    assert {:error, %Cloak.MissingCipher{}} = Vault.decrypt(lost)
    assert {:error, %Cloak.MissingCipher{}} = Vault.decrypt("x")

    assert %{counts: %{values: values}} = Reencryption.run()

    for column <- @columns,
        do: assert(values[column] == %{previous_id => 0, new_id => 0, :unreadable => 1})

    assert values["oban_jobs.args"] == %{previous_id => 1, new_id => 0, :unreadable => 1}
    assert stored_columns() == lost_columns
    assert Repo.reload!(job).args == job.args
  end

  defp use_keys({key, decrypt_only_keys}) do
    {:ok, config} = Vault.init(key: key, decrypt_only_keys: decrypt_only_keys)
    save_config(config)
  end

  defp save_config(config) do
    :sys.replace_state(Vault, fn _config -> config end)
    :ok = GenServer.call(Vault, :save_config)
  end

  defp seed_columns! do
    organization_id = admin_fixture().member.organization_id

    credential =
      Ash.Seed.seed!(Credential, %{
        organization_id: organization_id,
        status: :working,
        auth_type: :token,
        credentials: "credentials"
      })

    Ash.Seed.seed!(OfflineCertificate, %{
      organization_id: organization_id,
      credential_id: credential.id,
      certificate: "certificate"
    })

    Ash.Seed.seed!(OnboardingDraft, %{
      token_hash: :crypto.strong_rand_bytes(32),
      ksef_credentials: "draft",
      last_activity_at: DateTime.utc_now()
    })

    Ash.Seed.seed!(
      StripeConnection,
      %{
        organization_id: organization_id,
        api_key: "api key",
        refresh_token: "stripe refresh",
        events_since: DateTime.utc_now()
      },
      tenant: organization_id
    )

    credential
  end

  defp stored_columns do
    for name <- @columns do
      [table, column] = String.split(name, ".")
      Repo.query!("SELECT #{column} FROM #{table}").rows
    end
  end

  defp insert_job!(worker, args) do
    # Inserted past Oban, which runs a job at once in tests.
    args
    |> Map.put("organization_id", "org")
    |> worker.new(schedule_in: 3600)
    |> Repo.insert!(prefix: "oban")
  end

  defp encrypt(value), do: value |> Vault.encrypt!() |> Base.encode64()

  defp decrypted_args(job) do
    Map.new(Repo.reload!(job).args, fn
      {"organization_id", id} -> {"organization_id", id}
      {name, value} -> {name, value |> Base.decode64!() |> Vault.decrypt!()}
    end)
  end
end
