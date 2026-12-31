defmodule Firmowid.Vault.Reencryption do
  @moduledoc """
  Moves every stored value of `Firmowid.Vault` to the key that encrypts now, and counts the values
  under each key. A person runs both in the production container when the key is replaced:

      bin/firmowid rpc 'IO.inspect(Firmowid.Vault.Reencryption.count())'
      bin/firmowid rpc 'IO.inspect(Firmowid.Vault.Reencryption.run())'

  The values are the attributes of type `Firmowid.Ksef.EncryptedBinaryType`, found in the
  resources, and the encrypted arguments of Oban jobs. Jobs are covered in every state: a finished
  job is kept for 30 days and can be retried by hand, and an unfinished one carries the KSeF
  session.

  Rows are written past Ash, so `updated_at` (which marks a certificate refresh under way),
  notifications and events stay as they are. Each row has its own short transaction, so a run can be
  stopped and started again at any time.

  A running job can pass a ciphertext it read before the run on to the next job, so a single run is
  not the end: the previous key can go when a later count shows no value under it.
  """

  import Ecto.Query

  alias Ash.Resource.Info
  alias Firmowid.Ksef.EncryptedBinaryType
  alias Firmowid.Repo
  alias Firmowid.Vault

  @batch_size 500

  @typedoc """
  The configured keys and, for each place, the number of values under each of them. `:unreadable`
  values open with none of the keys.
  """
  @type counts :: %{
          encrypting_key: Vault.key_id(),
          decrypt_only_keys: [Vault.key_id()],
          values: %{String.t() => %{(Vault.key_id() | :unreadable) => non_neg_integer()}}
        }

  @doc "Counts the stored values under each key. Changes nothing."
  @spec count :: counts()
  def count do
    [encrypting_key | decrypt_only_keys] = key_ids = Vault.key_ids()
    none = Map.from_keys([:unreadable | key_ids], 0)

    values =
      Map.new(sources(), fn source ->
        found =
          source
          |> stream_rows()
          |> Stream.flat_map(fn {_id, stored} -> keys_of(stored) end)
          |> Enum.frequencies()

        {source.name, Map.merge(none, found)}
      end)

    %{encrypting_key: encrypting_key, decrypt_only_keys: decrypt_only_keys, values: values}
  end

  @doc """
  Re-encrypts the values that are under a decrypt-only key and returns the number of rows changed
  in each place, with the counts afterwards. A row with a value that no key opens is left as it is.
  """
  @spec run :: %{reencrypted_rows: %{String.t() => non_neg_integer()}, counts: counts()}
  def run do
    reencrypted_rows =
      Map.new(sources(), fn source ->
        changed =
          source
          |> stream_rows()
          |> Stream.filter(fn {_id, stored} -> outdated?(stored) end)
          |> Enum.count(fn {id, _stored} -> reencrypt_row(source, id) == :reencrypted end)

        {source.name, changed}
      end)

    %{reencrypted_rows: reencrypted_rows, counts: count()}
  end

  defp sources do
    columns =
      for domain <- Application.fetch_env!(:firmowid, :ash_domains),
          resource <- Ash.Domain.Info.resources(domain),
          %{type: EncryptedBinaryType, source: column} <- Info.attributes(resource) do
        table = AshPostgres.DataLayer.Info.table(resource)

        %{
          name: "#{table}.#{column}",
          column: column,
          query: from(row in table, where: not is_nil(field(row, ^column)))
        }
      end

    jobs = %{
      name: "oban_jobs.args",
      column: :args,
      query:
        from(job in "oban_jobs",
          prefix: "oban",
          where: fragment("?::text LIKE ?", job.args, ^"%\"#{base64_prefix()}%")
        )
    }

    [jobs | columns]
  end

  defp stream_rows(%{query: query, column: column}) do
    page =
      from(row in query,
        order_by: row.id,
        limit: @batch_size,
        select: {row.id, field(row, ^column)}
      )

    page
    |> Repo.all()
    |> Stream.iterate(fn rows ->
      {last_id, _stored} = List.last(rows)
      Repo.all(from(row in page, where: row.id > ^last_id))
    end)
    |> Stream.take_while(&(&1 != []))
    |> Stream.concat()
  end

  defp reencrypt_row(source, id) do
    # The transaction locks this one row and waits for nothing else, so it cannot block the deletion
    # of the row's company in turn.
    # credo:disable-for-next-line Checks.RequireTransactionTenant
    {:ok, result} = Repo.transaction(fn -> reencrypt_locked_row(source, id) end)
    result
  end

  defp reencrypt_locked_row(%{name: name, query: query, column: column}, id) do
    row = from(row in query, where: row.id == ^id)
    stored_value = from(row in row, select: field(row, ^column))
    stored = Repo.one(from(row in stored_value, lock: "FOR UPDATE"))

    # The row may have been deleted or written again since it was listed.
    if stored && outdated?(stored) do
      reencrypted = replace_ciphertexts(stored, &Vault.encrypt!(Vault.decrypt!(&1)))
      Repo.update_all(row, set: [{column, reencrypted}])
      written = Repo.one!(stored_value)

      if outdated?(written) or decrypted(written) != decrypted(stored) do
        raise "#{name}: a re-encrypted value differs from the original, so its row was left unchanged"
      end

      :reencrypted
    else
      :unchanged
    end
  end

  defp outdated?(stored) do
    keys = keys_of(stored)
    :unreadable not in keys and Enum.any?(keys, &(&1 != hd(Vault.key_ids())))
  end

  defp keys_of(stored) do
    for ciphertext <- ciphertexts(stored) do
      case Vault.decrypt_with_key(ciphertext) do
        {:ok, key_id, _plaintext} -> key_id
        {:error, _error} -> :unreadable
      end
    end
  end

  defp decrypted(stored), do: replace_ciphertexts(stored, &Vault.decrypt!/1)

  # A column holds one ciphertext; the arguments of a job hold them in Base64 among other values.
  defp ciphertexts(column) when is_binary(column), do: [column]
  defp ciphertexts(args), do: for({_name, arg} <- args, encrypted?(arg), do: Base.decode64!(arg))

  defp replace_ciphertexts(column, fun) when is_binary(column), do: fun.(column)

  defp replace_ciphertexts(args, fun) do
    Map.new(args, fn {name, arg} ->
      {name, if(encrypted?(arg), do: arg |> Base.decode64!() |> fun.() |> Base.encode64(), else: arg)}
    end)
  end

  defp encrypted?(arg), do: is_binary(arg) and String.starts_with?(arg, base64_prefix())

  # The prefix has 12 bytes, so its Base64 is a prefix of the ciphertext's.
  defp base64_prefix, do: Base.encode64(Vault.ciphertext_prefix())
end
