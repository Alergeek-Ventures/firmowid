defmodule Mix.Tasks.Check do
  @shortdoc "Runs code quality checks with timings and failure details"
  @moduledoc """
  Runs the local verification loop without formatting source files.

  Strict compilation runs first and always covers the whole tree; compilation
  failure skips the remaining checks, which would compile implicitly. Any other
  failure still runs every remaining check, so one run reports all problems.
  Each executed check reports elapsed time and its real subprocess exit status.
  Child output is shown only on failure or with --verbose.

  By default every other check is scoped to the current change: the files
  changed since the merge base with `origin/main`, including staged, unstaged
  and untracked files (without a merge base, everything is checked).

    * Format and Credo check only changed files, or the whole tree when a
      shared configuration changed.
    * The template check reads every `.heex` file, when one of them or the
      checks changed.
    * The Markdown check runs only when guides under `priv/guides/` changed,
      and then only on the changed guide files.
    * The translation catalog check runs when fetched catalogs exist locally
      (they are gitignored, so git cannot report their edits, and the check
      only parses them); without them it is skipped.
    * Tests run only for test files colocated with the change: changed test
      files and the tests in the same feature area (`<area>/` under every
      `lib/<app>/`, so a domain change also runs its web and MCP tests) as a
      changed source file, plus the landing tests when guide or landing
      content changed. The full suite runs instead when the change can affect
      tests outside the changed area (configuration, `mix.exs`/`mix.lock`,
      Gettext catalogs, migrations, test support), or when the scoped
      selection is large. When no changed source file has colocated tests,
      Tests is skipped; CI runs the full suite on all files.

  `--all` runs every check on the whole tree. Dialyzer, translation
  extraction, Sobelow, design tokens, the comparison of resources with their
  snapshots and the dependency licence checks run only in CI, the final gate.

  ## Usage

      mix check
      mix check --all       # Check the whole tree, not only the change
      mix check --no-test   # Tests are verified separately
      mix check --external  # Include tests calling real third-party APIs
      mix check --verbose   # Stream all child output, including successful checks

  Tests tagged `:external` are excluded unless `--external` is given.
  Unknown options and positional arguments are rejected.
  """

  use Mix.Task

  # A change under these paths can alter the result for files that did not change.
  @format_config_paths [".formatter.exs", "mix.lock"]
  @credo_config_paths [".credo.exs", "checks/", "mix.exs", "mix.lock"]

  # Changes that can affect any test, so the scoped selection cannot be trusted.
  @full_suite_paths [
    "config/",
    "priv/gettext/",
    "lib/test/",
    "priv/repo/",
    "priv/resource_snapshots/"
  ]
  @full_suite_files ["mix.exs", "mix.lock", "lib/test_helper.exs"]

  # Content that the landing tests exercise, mirroring the CI short path.
  @landing_content_paths [
    "priv/guides/",
    "priv/landing/",
    "priv/static/landing/",
    "priv/static/images/guides/",
    "priv/static/images/landing/"
  ]

  # Directory names that describe a technical layer, not a feature area; they
  # only match tests in the same app.
  @layer_areas ["utilities", "support", "components"]

  # As in CI: the test files compile only when they run, so their warnings show only here.
  @test_task ["test", "--warnings-as-errors"]

  # Above this many test files the scoped selection is no longer a quick subset.
  @max_scoped_test_files 80

  @impl Mix.Task
  @doc "Runs the selected verification checks and exits with the first failing child status."
  @spec run([String.t()]) :: :ok
  def run(args) do
    options = parse_options!(args)
    verbose = Keyword.get(options, :verbose, false)
    compilation = run_check("Compiling", ["compile", "--warnings-as-errors"], verbose)

    results =
      case compilation do
        {_name, 0} ->
          checks = selected_checks(options)

          Enum.map(checks, fn
            {name, {:skip, reason}} ->
              skip_check(name, reason)

            {name, {:run, note, task_args}} ->
              if note, do: IO.puts(note)
              run_check(name, task_args, verbose)

            {name, task_args} ->
              run_check(name, task_args, verbose)
          end)

        _failed ->
          Enum.map(
            ["Format", "Markdown", "Translations", "Credo", "Templates", "Tests"],
            fn name ->
              skip_check(name, "compilation failed")
            end
          )
      end

    summarize([compilation | results])
  end

  defp parse_options!(args) do
    {options, rest} =
      OptionParser.parse!(args,
        strict: [all: :boolean, test: :boolean, external: :boolean, verbose: :boolean]
      )

    if rest != [], do: Mix.raise("Unexpected arguments: #{Enum.join(rest, " ")}")

    options
  end

  defp selected_checks(options) do
    {changed, deleted} = changed_scope_for(options)
    scoped = if changed == :all, do: :all, else: changed ++ deleted

    [
      {"Format",
       scoped_args(
         ["format", "--check-formatted"],
         changed,
         @format_config_paths,
         &format_input?/1
       )},
      {"Markdown", markdown_check(changed)},
      {"Translations", translations_check(scoped)},
      {"Credo", scoped_args(["credo", "--strict"], changed, @credo_config_paths, &credo_input?/1)},
      {"Templates", templates_check(changed)},
      test_check(options, scoped)
    ]
  end

  # Deleted files cannot be formatted or linted, so they stay out of `changed`;
  # they still count for the Tests scope below.
  defp changed_scope_for(options) do
    if Keyword.get(options, :all, false) do
      {:all, []}
    else
      case changed_scope() do
        :all -> {:all, []}
        {:ok, files, deleted} -> {files, deleted}
      end
    end
  end

  defp markdown_check(:all), do: ["cmd", "oxfmt", "--check", "priv/guides"]

  defp markdown_check(changed) do
    guides =
      Enum.filter(
        changed,
        &(String.starts_with?(&1, "priv/guides/") and
            Path.extname(&1) in [".md", ".yml", ".yaml"])
      )

    case guides do
      [] -> {:skip, "no changed guides"}
      files -> ["cmd", "oxfmt", "--check" | files]
    end
  end

  defp templates_check(:all), do: ["heex.check"]

  defp templates_check(changed) do
    template_or_check? =
      &(Path.extname(&1) == ".heex" or String.starts_with?(&1, @credo_config_paths))

    if Enum.any?(changed, template_or_check?),
      do: ["heex.check"],
      else: {:skip, "no changed templates"}
  end

  defp translations_check(:all), do: ["translations.check"]

  defp translations_check(_changed) do
    if fetched_catalogs_present?() do
      ["translations.check"]
    else
      {:skip, "translated catalogs not fetched locally"}
    end
  end

  # Scoped runs validate only when the translated catalogs are present locally:
  # they are gitignored fetches, so git cannot report their edits, and without
  # them the check can only fail on the missing files. It only parses the
  # catalogs, so running it whenever they exist is cheap.
  defp fetched_catalogs_present? do
    Enum.any?(Firmowid.Translations.domains(), fn domain ->
      Enum.any?(Firmowid.Translations.locales(), fn locale ->
        path = Path.join(["priv/gettext", locale, "LC_MESSAGES", domain <> ".po"])
        File.exists?(path)
      end)
    end)
  end

  defp test_check(options, changed) do
    if Keyword.get(options, :test, true) do
      {"Tests", test_args(changed, Keyword.get(options, :external, false))}
    else
      {"Tests", {:skip, "--no-test"}}
    end
  end

  # The note is printed by run/1 right before the Tests check runs, so a failed
  # compilation never announces a test selection that will not run.
  defp test_args(:all, external), do: {:run, nil, @test_task ++ external_args(external)}

  defp test_args(changed, external) do
    selection = scoped_test_files(changed)
    test_args = @test_task ++ external_args(external)

    cond do
      full_suite?(changed) ->
        {:run, "Tests: full suite (change can affect tests outside the changed area)", test_args}

      selection == [] ->
        if Enum.any?(changed, &lib_source?/1) do
          {:skip, "no tests colocated with the change; CI runs the full suite"}
        else
          {:skip, "no tests for changed files"}
        end

      length(selection) > @max_scoped_test_files ->
        {:run, "Tests: full suite (#{length(selection)} colocated test files is not a quick subset)", test_args}

      true ->
        {:run, "Tests: #{length(selection)} test file(s) colocated with the change",
         @test_task ++ selection ++ external_args(external)}
    end
  end

  defp external_args(true), do: ["--include", "external"]
  defp external_args(false), do: []

  defp full_suite?(changed) do
    Enum.any?(changed, fn path ->
      String.starts_with?(path, @full_suite_paths) or path in @full_suite_files
    end)
  end

  defp lib_source?(path) do
    String.starts_with?(path, "lib/") and
      Path.extname(path) in [".ex", ".exs", ".heex"] and
      not String.ends_with?(path, "_test.exs")
  end

  # Tests colocated with the change: every test in the feature area of a changed
  # lib/ file, changed test files themselves (covered by their area), and the
  # landing tests for changed guide/landing content.
  defp scoped_test_files(changed) do
    all_tests = Path.wildcard("lib/**/*_test.exs")

    area_tests =
      changed
      |> Enum.filter(&String.starts_with?(&1, "lib/"))
      |> Enum.flat_map(&area_test_files(&1, all_tests))

    landing_tests =
      if Enum.any?(changed, &landing_content?/1) do
        Enum.filter(all_tests, &String.starts_with?(&1, "lib/firmowid_web/landing/"))
      else
        []
      end

    (area_tests ++ landing_tests) |> Enum.uniq() |> Enum.sort()
  end

  defp landing_content?(path) do
    String.starts_with?(path, @landing_content_paths) or path == "priv/static/llms.txt"
  end

  # lib/<app>/<area>/... files are tested by the whole area in every app, so a
  # domain change also runs its web and MCP tests; a file directly in lib/<app>/
  # only by the tests living next to it.
  defp area_test_files(path, all_tests) do
    case Path.split(path) do
      ["lib", app, _file] ->
        Enum.filter(all_tests, &(Path.dirname(&1) == "lib/#{app}"))

      ["lib", app, area | _rest] ->
        if area in @layer_areas do
          prefix = "lib/#{app}/#{area}/"
          Enum.filter(all_tests, &String.starts_with?(&1, prefix))
        else
          Enum.filter(all_tests, &in_area?(&1, area))
        end

      _ ->
        []
    end
  end

  defp in_area?(test_path, area) do
    case Path.split(test_path) do
      ["lib", _app, ^area | _rest] -> true
      _ -> false
    end
  end

  # Checks every file when the scope is unknown or a shared configuration changed.
  defp scoped_args(task_args, :all, _config_paths, _input?), do: task_args

  defp scoped_args(task_args, changed, config_paths, input?) do
    config_changed? = Enum.any?(changed, &String.starts_with?(&1, config_paths))

    case Enum.filter(changed, input?) do
      _files when config_changed? -> task_args
      [] -> {:skip, "no changed files"}
      files -> task_args ++ files
    end
  end

  defp format_input?(path) do
    Path.extname(path) in [".ex", ".exs", ".heex"] and
      (Path.dirname(path) == "." or
         String.starts_with?(path, ["config/", "lib/", "priv/", "scripts/"]))
  end

  # Credo's default scope; migrations, seeds and config are not linted in CI either.
  defp credo_input?(path), do: Path.extname(path) in [".ex", ".exs"] and String.starts_with?(path, "lib/")

  # Committed, staged, unstaged and untracked changes since the branch left main.
  # Without a merge base (for example no origin/main), every file is checked.
  defp changed_scope do
    with {:ok, base} <- git(["merge-base", "HEAD", "origin/main"]),
         {:ok, diff} <- git(["diff", "--name-only", "--diff-filter=d", String.trim(base)]),
         {:ok, deleted} <- git(["diff", "--name-only", "--diff-filter=D", String.trim(base)]),
         {:ok, untracked} <- git(["ls-files", "--others", "--exclude-standard"]) do
      files = String.split(diff <> untracked, "\n", trim: true)
      {:ok, files, String.split(deleted, "\n", trim: true)}
    else
      :error -> :all
    end
  end

  defp git(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} -> {:ok, output}
      {_output, _status} -> :error
    end
  end

  defp skip_check(name, reason) do
    IO.puts("#{String.pad_trailing(name, 22)} SKIP (#{reason}; not run)")
    {name, :skipped}
  end

  defp run_check(name, args, verbose) do
    padded_name = String.pad_trailing(name, 22)
    IO.write("#{padded_name} ")
    started_at = System.monotonic_time(:millisecond)

    # This is a Mix task, not application code; children must use its selected environment.
    # credo:disable-for-next-line Credo.Check.Warning.MixEnv
    command_options = [stderr_to_stdout: true, env: [{"MIX_ENV", Atom.to_string(Mix.env())}]]

    command_options =
      if verbose do
        IO.puts("(progress below)")
        Keyword.put(command_options, :into, IO.stream(:stdio, :line))
      else
        command_options
      end

    # Separate VMs preserve ExUnit's at_exit status and isolate Dialyzer's halt,
    # formatter compilation and task state without replacing the group leader.
    {output, exit_code} =
      System.cmd(System.find_executable("mix") || "mix", args, command_options)

    elapsed = Float.round((System.monotonic_time(:millisecond) - started_at) / 1000, 1)
    if verbose, do: IO.write("#{padded_name} ")

    if exit_code == 0 do
      IO.puts(IO.ANSI.green() <> "OK (#{elapsed}s)" <> IO.ANSI.reset())
    else
      IO.puts(IO.ANSI.red() <> "FAIL (exit #{exit_code}; #{elapsed}s)" <> IO.ANSI.reset())
      if not verbose, do: IO.puts("\n#{output}")
    end

    {name, exit_code}
  end

  defp summarize(results) do
    failures = Enum.filter(results, fn {_name, status} -> is_integer(status) and status != 0 end)
    skipped = Enum.count(results, fn {_name, status} -> status == :skipped end)
    IO.puts("")

    case failures do
      [] ->
        IO.puts(IO.ANSI.green() <> "All selected checks passed (#{skipped} skipped)." <> IO.ANSI.reset())

      [{_name, exit_code} | _] ->
        IO.puts(
          IO.ANSI.red() <>
            "#{length(failures)} check(s) failed (#{skipped} skipped)." <> IO.ANSI.reset()
        )

        System.halt(exit_code)
    end
  end
end
