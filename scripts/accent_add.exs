Mix.install([{:req, "~> 0.7.4"}, {:expo, "~> 1.1"}],
  lockfile: Path.expand("../mix.lock", __DIR__)
)

Code.require_file("../lib/firmowid/translations.ex", __DIR__)

defmodule Firmowid.Translations.AccentAdd do
  @moduledoc """
  Adds new source strings with their Polish and Ukrainian values to Accent.

  Accent cannot add one key: a sync uploads the whole English document and removes every
  key the file lacks, so two uploads built from the same export delete each other's keys.
  This script is the only writer of that document. It holds a lock, the Git ref
  "refs/locks/accent" of the repository, from the export until the key check after the sync,
  so uploads from every machine that can push run one after another.

  The input is a JSON list. Plural values are the forms for slots 0, 1 and 2:

      [
        {"msgid": "Save", "msgctxt": "landing-billing-discount", "pl": "...", "uk": "..."},
        {"msgid": "%{count} day", "msgid_plural": "%{count} days",
         "pl": ["...", "...", "..."], "uk": ["...", "...", "..."]}
      ]

  A repeated run adds only the keys Accent lacks and writes only the values it lacks, so it
  also finishes a run that was interrupted.
  """

  alias Expo.Message
  alias Firmowid.Translations

  @root Path.expand("..", __DIR__)
  @usage "usage: elixir scripts/accent_add.exs ENTRIES.json"

  @lock_ref "refs/locks/accent"
  # The run that held a lock this old, in seconds, is dead: the next one takes the lock over.
  @lock_ttl 600
  # A sync starts only while the lock is younger than this, so that together with
  # @sync_timeout it ends before another run may take the lock over.
  @sync_deadline 300
  @sync_timeout 120_000
  # Longer than @lock_ttl: a run that waits for a dead one still gets its turn.
  @lock_wait 900
  @lock_poll 5_000
  @request_timeout 60_000
  # The most Accent returns at once. A locale has a few hundred empty values.
  @page_size 10_000

  @translations_query """
  query($project: ID!, $revision: ID!, $pageSize: Int!) {
    viewer { project(id: $project) { revision(id: $revision) {
      translations(pageSize: $pageSize, isTextEmpty: true) { entries { id key document { path } } }
    } } }
  }
  """
  @revisions_query """
  query($project: ID!) {
    viewer { project(id: $project) { revisions { id language { slug } } } }
  }
  """
  @correct_mutation """
  mutation($id: ID!, $text: String!) {
    correctTranslation(id: $id, text: $text) { errors translation { correctedText } }
  }
  """

  @doc "Adds the entries of a JSON file and returns once Accent exports all their values."
  @spec run([String.t()]) :: :ok
  def run([path]) do
    entries = path |> File.read!() |> JSON.decode!() |> Enum.map(&drop_blank_identity/1)
    source = source_catalog!(entries)
    wanted = Map.new(Translations.locales(), &{&1, translated_catalog!(entries, source, &1)})
    accent = accent()

    refuse_other_values!(accent, wanted)

    if missing(source, export(accent, "en")) != [] do
      with_lock(fn lock -> add_keys(accent, source, lock) end)
    end

    Enum.each(wanted, fn {locale, catalog} -> write_values(accent, locale, catalog) end)
    Enum.each(wanted, fn {locale, catalog} -> verify!(accent, source, locale, catalog) end)

    IO.puts("Accent holds #{length(entries)} entries in #{Enum.join(Translations.locales(), " and ")}.")
  end

  def run(_args), do: raise(RuntimeError, message: @usage)

  # An empty context is another key for Accent and CI than no context.
  defp drop_blank_identity(entry),
    do: Map.reject(entry, fn {field, value} -> field in ["msgctxt", "msgid_plural"] and value in ["", nil] end)

  # The entries as they go into the English document. Its plurals have three empty slots,
  # because Accent gives a translation as many forms as the English entry has.
  defp source_catalog!(entries) do
    messages = Enum.map(entries, &message(&1, if(&1["msgid_plural"], do: ["", "", ""], else: "")))
    extracted = @root |> Path.join("priv/gettext/default.pot") |> Expo.PO.parse_file!() |> keys()

    for message <- messages do
      if !MapSet.member?(extracted, key(message)) do
        raise "not in priv/gettext/default.pot (run mix gettext.extract first): #{inspect(message.msgid)}"
      end

      # Its export (Langue.Formatter.Gettext.Serializer) drops the context of a plural and keeps
      # one line of a context and of its msgid, which can break the document for everyone.
      if message.msgctxt &&
           (is_struct(message, Message.Plural) or "#{message.msgid}#{message.msgctxt}" =~ "\n") do
        raise "Accent cannot keep a msgctxt on a plural or with several lines: #{inspect(message.msgid)}"
      end
    end

    %Expo.Messages{messages: messages}
  end

  defp translated_catalog!(entries, source, locale) do
    catalog = %Expo.Messages{messages: Enum.map(entries, &message(&1, Map.fetch!(&1, locale)))}
    validate!(source, catalog, locale)
    catalog
  end

  defp message(%{"msgid_plural" => plural} = entry, forms) when is_list(forms) do
    %Message.Plural{
      msgid: [entry["msgid"]],
      msgid_plural: [plural],
      msgctxt: context(entry),
      msgstr: forms |> Enum.with_index() |> Map.new(fn {form, slot} -> {slot, [form]} end)
    }
  end

  defp message(entry, text) when is_binary(text) and not is_map_key(entry, "msgid_plural"),
    do: %Message.Singular{msgid: [entry["msgid"]], msgctxt: context(entry), msgstr: [text]}

  defp message(entry, _values),
    do: raise("a plural takes a list of three forms and a singular one string: #{inspect(entry["msgid"])}")

  defp context(%{"msgctxt" => context}), do: [context]
  defp context(_entry), do: nil

  # Three plural forms, no empty value and the same placeholders, as CI checks them.
  defp validate!(source, catalog, locale) do
    projected = Translations.catalog_for_source(source, catalog, "default", locale)

    case Translations.validate_catalog(source, projected, "default", locale) do
      :ok -> :ok
      {:error, message} -> raise message
    end
  end

  defp keys(catalog), do: catalog |> Translations.source_messages() |> MapSet.new(&key/1)

  # With the plural, which Expo's key leaves out: Accent keeps a singular and a plural of the
  # same msgid under different keys.
  defp key(message), do: {Message.key(message), IO.iodata_to_binary(Map.get(message, :msgid_plural) || "")}

  defp missing(source, catalog) do
    present = keys(catalog)
    Enum.reject(source.messages, &MapSet.member?(present, key(&1)))
  end

  # The values of a catalog by the key Accent's API shows for them.
  defp values(catalog) do
    for message <- Translations.source_messages(catalog),
        {key, text} <- message_values(message),
        into: %{} do
      {key, IO.iodata_to_binary(text)}
    end
  end

  defp message_values(%Message.Plural{} = message),
    do: Enum.map(message.msgstr, fn {slot, text} -> {"#{message.msgid}.[#{slot}]", text} end)

  defp message_values(%Message.Singular{msgctxt: nil} = message), do: [{"#{message.msgid}", message.msgstr}]

  defp message_values(%Message.Singular{} = message),
    do: [{"#{message.msgid}.__CONTEXT__#{message.msgctxt}", message.msgstr}]

  # This script adds. A value somebody already wrote is changed by hand, on purpose.
  defp refuse_other_values!(accent, wanted) do
    for {locale, catalog} <- wanted do
      current = accent |> export(locale) |> values()

      for {key, text} <- values(catalog), Map.get(current, key, "") not in ["", text] do
        raise "Accent already has another #{locale} value for #{inspect(key)}: #{inspect(current[key])}"
      end
    end
  end

  defp add_keys(accent, source, lock) do
    before = export_all(accent)
    document = request!(accent, :get, "/export", params: export_params("en"))
    new = missing(source, Expo.PO.parse_string!(document))

    if new != [] do
      refuse_plural_collisions!(new ++ Expo.PO.parse_string!(document).messages)
      form = sync_form(document, new)
      refuse_removals!(request!(accent, :post, "/sync/peek", form_multipart: form))

      if keys(export(accent, "en")) != before["en"] do
        raise "the English document changed during this run; something other than this script writes to it"
      end

      ensure_held!(lock)
      sync!(accent, form)
      check_keys!(before, export_all(accent), new)
    end
  end

  # Accent's own export with the new entries at its end: the extracted POT has only two
  # plural forms and would remove the third one from every translation.
  defp sync_form(document, new) do
    file = [document, "\n", Expo.PO.compose(%Expo.Messages{messages: new})]

    [
      project_id: project(),
      language: "en",
      document_format: "gettext",
      document_path: document_path(),
      sync_type: "passive",
      file: {IO.iodata_to_binary(file), filename: "default.po"}
    ]
  end

  # Accent stores the forms of the plural "X" as "X.__KEY__0" and so on, and its export groups
  # keys by the part before "__KEY__". The singular "X." falls into that group: it disappears
  # and the plural gets a fourth form, which breaks the catalog for everyone. Peek shows nothing.
  defp refuse_plural_collisions!(messages) do
    {plurals, singulars} = Enum.split_with(messages, &is_struct(&1, Message.Plural))
    groups = MapSet.new(plurals, &"#{&1.msgid}.")

    for %{msgctxt: nil} = message <- singulars, MapSet.member?(groups, "#{message.msgid}") do
      raise "Accent cannot keep #{inspect(message.msgid)} beside the plural without the full stop; reword one of them"
    end
  end

  defp refuse_removals!(peek) do
    operations =
      peek |> JSON.decode!() |> get_in(["data", "operations"]) |> Map.values() |> List.flatten()

    case Enum.reject(operations, &(&1["action"] in ["new", "renew"])) do
      [] ->
        :ok

      [other | _rest] = others ->
        raise "Accent would do more than add keys (#{length(others)} operations), for example " <>
                "#{other["action"]} #{inspect(other["key"])}"
    end
  end

  # Without an answer the sync may still be running, and a lock released now would let the
  # next run export a document that is about to change. The task limits the whole request:
  # receive_timeout alone does not count the upload.
  defp sync!(accent, form) do
    task =
      Task.async(fn ->
        Req.post(accent, url: "/sync", form_multipart: form, receive_timeout: @sync_timeout)
      end)

    case Task.yield(task, @sync_timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, %Req.Response{status: 200}}} ->
        :ok

      {:ok, {:ok, %Req.Response{status: status}}} when status in 400..499 ->
        raise "Accent refused the sync (HTTP #{status})"

      _unknown ->
        throw(:sync_outcome_unknown)
    end
  end

  defp export_all(accent), do: Map.new(["en" | Translations.locales()], &{&1, accent |> export(&1) |> keys()})

  defp check_keys!(before, later, new) do
    added = MapSet.new(new, &key/1)

    for {locale, keys} <- before do
      lost = keys |> MapSet.union(added) |> MapSet.difference(later[locale]) |> Enum.to_list()

      if lost != [],
        do: raise("after the sync #{locale} lacks #{length(lost)} keys: #{inspect(lost)}")
    end
  end

  defp write_values(accent, locale, catalog) do
    records = empty_records(accent, locale)

    for {key, text} <- values(catalog), id = records[key] do
      case graphql!(accent, @correct_mutation, %{id: id, text: text}) do
        %{
          "correctTranslation" => %{"errors" => nil, "translation" => %{"correctedText" => ^text}}
        } ->
          :ok

        _refused ->
          raise "Accent did not save the #{locale} value of #{inspect(key)} (it also answers so when the key may not write)"
      end
    end
  end

  defp empty_records(accent, locale) do
    %{"viewer" => %{"project" => %{"revisions" => revisions}}} =
      graphql!(accent, @revisions_query, %{project: project()})

    %{"id" => revision} = Enum.find(revisions, &(&1["language"]["slug"] == locale))
    variables = %{project: project(), revision: revision, pageSize: @page_size}

    %{"viewer" => %{"project" => %{"revision" => %{"translations" => %{"entries" => entries}}}}} =
      graphql!(accent, @translations_query, variables)

    for entry <- entries,
        entry["document"]["path"] == document_path(),
        into: %{},
        do: {entry["key"], entry["id"]}
  end

  defp verify!(accent, source, locale, catalog) do
    exported = export(accent, locale)
    validate!(source, exported, locale)
    current = values(exported)

    for {key, text} <- values(catalog), current[key] != text do
      raise "Accent exports another #{locale} value for #{inspect(key)}: #{inspect(current[key])}"
    end
  end

  # Accent's API

  # Req hides the key when it prints a request, so the key cannot reach a log with an error.
  defp accent do
    Req.new(
      base_url: config()["apiUrl"],
      auth: {:bearer, api_key()},
      receive_timeout: @request_timeout,
      retry: false,
      redirect: false,
      decode_body: false
    )
  end

  defp config, do: @root |> Path.join("accent.json") |> File.read!() |> JSON.decode!()
  defp project, do: config()["project"]
  defp document_path, do: config() |> get_in(["files", Access.at!(0), "source"]) |> Path.dirname()

  defp export(accent, locale),
    do: accent |> request!(:get, "/export", params: export_params(locale)) |> Expo.PO.parse_string!()

  defp export_params(locale) do
    [
      project_id: project(),
      document_path: document_path(),
      document_format: "gettext",
      language: locale,
      order_by: "index"
    ]
  end

  defp graphql!(accent, query, variables) do
    case accent
         |> request!(:post, "/graphql", json: %{query: query, variables: variables})
         |> JSON.decode!() do
      %{"errors" => errors} -> raise "Accent refused a query: #{inspect(errors)}"
      %{"data" => data} -> data
    end
  end

  defp request!(accent, method, path, options) do
    case Req.request(accent, [method: method, url: path] ++ options) do
      {:ok, %Req.Response{status: 200, body: body}} -> body
      {:ok, %Req.Response{status: status}} -> raise "Accent answered #{path} with HTTP #{status}"
      {:error, error} -> raise "Accent did not answer #{path}: #{error_reason(error)}"
    end
  end

  # Never the whole message: for an invalid header it contains the key.
  defp error_reason(%Req.TransportError{reason: reason}), do: inspect(reason)
  defp error_reason(%module{}), do: inspect(module)

  # The key that may write: CI's ACCENT_API_KEY is read-only.
  defp api_key do
    with nil <- System.get_env("ACCENT_API_KEY") do
      command =
        "exec infisical secrets get ACCENT_API_KEY --domain https://infisical.alergeek.me " <>
          "--env=dev --path=/dev --plain --silent </dev/null 2>/dev/null"

      case System.cmd("sh", ["-c", command], cd: @root) do
        {output, 0} when output != "" ->
          String.trim(output)

        _failed ->
          raise "no ACCENT_API_KEY: run infisical login --domain=https://infisical.alergeek.me"
      end
    end
  end

  # The lock

  defp with_lock(fun) do
    lock = acquire(System.os_time(:second) + @lock_wait)

    try do
      fun.(lock)
    catch
      :throw, :sync_outcome_unknown ->
        raise "Accent did not confirm the sync. The lock stays until it expires in #{div(@lock_ttl, 60)} minutes; " <>
                "then run this again"

      kind, reason ->
        release(lock)
        :erlang.raise(kind, reason, __STACKTRACE__)
    else
      result ->
        release(lock)
        result
    end
  end

  # The server creates or replaces the ref only if it still is what --force-with-lease names,
  # so of the runs that push at once exactly one gets the lock.
  defp acquire(deadline) do
    held = remote_lock()

    if held && lock_age(held) < @lock_ttl do
      wait("another run is adding keys to Accent", deadline)
    else
      lock = %{commit: lock_commit(), acquired_at: System.os_time(:second)}

      {output, status} = push(held, "#{lock.commit}:#{@lock_ref}")

      cond do
        status == 0 -> lock
        output =~ "rejected" -> wait("the lock was not granted: #{String.trim(output)}", deadline)
        true -> raise "could not push the lock: #{String.trim(output)}"
      end
    end
  end

  defp wait(reason, deadline) do
    if System.os_time(:second) > deadline,
      do: raise("gave up after #{div(@lock_wait, 60)} minutes: #{reason}")

    IO.puts("Waiting: #{reason}")
    Process.sleep(@lock_poll)
    acquire(deadline)
  end

  defp release(lock) do
    case push(lock.commit, ":#{@lock_ref}") do
      {_output, 0} ->
        :ok

      {output, _status} ->
        IO.puts(
          :stderr,
          "could not release the lock, it expires by itself: #{String.trim(output)}"
        )
    end
  end

  defp ensure_held!(lock) do
    # The age comes last: ls-remote may take long.
    if remote_lock() != lock.commit or System.os_time(:second) - lock.acquired_at > @sync_deadline do
      raise "this run took too long and may lose the lock; nothing was changed, run it again"
    end
  end

  defp remote_lock do
    case git!(["ls-remote", "origin", @lock_ref]) do
      "" -> nil
      line -> line |> String.split() |> hd()
    end
  end

  # A lock released since ls-remote may be gone from the server. It counts as fresh: ask again.
  defp lock_age(commit) do
    case git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", commit]) do
      {_output, 0} ->
        System.os_time(:second) - String.to_integer(git!(["show", "-s", "--format=%ct", commit]))

      _gone ->
        0
    end
  end

  # An empty commit. The random text makes it unique: two runs that pushed the same commit
  # would both be told that they have the lock.
  defp lock_commit do
    {tree, 0} = System.cmd("sh", ["-c", "git mktree </dev/null"], cd: @root)
    nonce = Base.encode16(:crypto.strong_rand_bytes(16), case: :lower)
    git!(["commit-tree", String.trim(tree), "-m", "chore: lock accent #{nonce}"])
  end

  # The repository's pre-push hook checks branches, and a lock is not one.
  defp push(expected, refspec),
    do: git(["push", "--no-verify", "--force-with-lease=#{@lock_ref}:#{expected}", "origin", refspec])

  # For output that is parsed: git's warnings go to the terminal instead.
  defp git!(arguments) do
    case System.cmd("git", arguments, cd: @root) do
      {output, 0} -> String.trim(output)
      {_output, status} -> raise "git #{hd(arguments)} failed (status #{status})"
    end
  end

  # In English, because acquire/1 looks for "rejected".
  defp git(arguments), do: System.cmd("git", arguments, cd: @root, stderr_to_stdout: true, env: [{"LC_ALL", "C"}])
end

Firmowid.Translations.AccentAdd.run(System.argv())
