defmodule Firmowid.Vault do
  @moduledoc """
  Encrypts credentials before they are stored and decrypts them.

  `CLOAK_VAULT_KEY` encrypts and decrypts. The keys in `CLOAK_VAULT_DECRYPT_ONLY_KEYS` only
  decrypt. They let the encrypting key be replaced while two releases run side by side during a
  deploy. Each step is a deploy of its own, so that every release reads what the one before and
  the one after it write:

  1. add the new key to the decrypt-only keys;
  2. swap the two: the new key encrypts, the previous one only decrypts;
  3. re-encrypt the stored values (`Firmowid.Vault.Reencryption`), which needs no deploy;
  4. once no value is left under the previous key, remove it.

  Every key writes the same tag, so a ciphertext does not say which key it needs: decryption tries
  the configured keys in turn. AES-GCM authenticates the ciphertext, so a wrong key is always
  recognised. A tag per key would need releases that know the new tags before one writes them.
  """
  use Cloak.Vault, otp_app: :firmowid

  alias Cloak.Ciphers.AES.GCM

  @tag "AES.GCM.V1"

  @typedoc "Names a key without revealing it: the start of its SHA-256."
  @type key_id :: String.t()

  @impl GenServer
  def init(config) do
    {key, config} = Keyword.pop!(config, :key)
    {decrypt_only_keys, config} = Keyword.pop(config, :decrypt_only_keys, [])

    # Cloak encrypts with the first cipher.
    ciphers = for key <- [key | decrypt_only_keys], do: {key_id(key), {GCM, tag: @tag, key: key}}

    {:ok, Keyword.put(config, :ciphers, ciphers)}
  end

  @impl Cloak.Vault
  def decrypt(ciphertext) do
    with {:ok, _key_id, plaintext} <- decrypt_with_key(ciphertext), do: {:ok, plaintext}
  end

  @impl Cloak.Vault
  def decrypt!(ciphertext) do
    case decrypt(ciphertext) do
      {:ok, plaintext} -> plaintext
      {:error, error} -> raise error
    end
  end

  @doc "Decrypts like `decrypt/1` and tells which key the ciphertext was written with."
  @spec decrypt_with_key(binary()) :: {:ok, key_id(), binary()} | {:error, Exception.t()}
  def decrypt_with_key(ciphertext)

  # Cloak crashes on a value too short to hold its header.
  def decrypt_with_key(ciphertext) when byte_size(ciphertext) < 2,
    do: {:error, Cloak.MissingCipher.exception(vault: __MODULE__)}

  def decrypt_with_key(ciphertext) do
    with {:ok, config} <- Cloak.Vault.read_config(@table_name) do
      Enum.find_value(
        config[:ciphers],
        {:error, Cloak.MissingCipher.exception(vault: __MODULE__)},
        fn {key_id, {module, opts}} ->
          # For a wrong key Cloak returns `{:ok, :error}`, which must not pass for a value.
          case module.decrypt(ciphertext, opts) do
            {:ok, plaintext} when is_binary(plaintext) -> {:ok, key_id, plaintext}
            _wrong_key -> nil
          end
        end
      )
    end
  end

  @doc "Returns the ids of the configured keys, the encrypting one first."
  @spec key_ids :: [key_id(), ...]
  def key_ids do
    {:ok, config} = Cloak.Vault.read_config(@table_name)
    Enum.map(config[:ciphers], fn {key_id, _cipher} -> key_id end)
  end

  @doc "Returns the bytes every ciphertext starts with."
  @spec ciphertext_prefix :: binary()
  def ciphertext_prefix, do: <<1, byte_size(@tag)>> <> @tag

  defp key_id(key), do: :sha256 |> :crypto.hash(key) |> Base.encode16(case: :lower) |> binary_part(0, 8)
end
