defmodule Mix.Tasks.Deps.Licenses do
  @shortdoc "Fails when a Hex package has a licence of the GPL family or SSPL"
  @moduledoc """
  Reads the licences each Hex package in `mix.lock` declares and fails on GPL, AGPL and SSPL.

  Every other licence passes, LGPL included. The npm packages follow the stricter
  `licenses:check` in `assets/package.json`, a list of allowed licences without GPL and SSPL.
  The AGPL lets Firmowid use some GPL packages, so this rule is stricter than the law:
  to accept one, except it here by its package name, with the reason.

  A package that declares several licences is refused when one of them is, because Hex does
  not say whether the user may choose. Packages fetched from Git carry no Hex metadata; the
  task names them and does not check them.

  ## Usage

      mix deps.licenses
  """

  use Mix.Task

  @lesser ~r/\bL(esser|ibrary)?[\s-]*(GPL|General Public Licen[cs]e)/i
  @refused ~r/GPL|SSPL|(General|GNU|Server[\s-]Side) Public Licen[cs]e/i

  @impl Mix.Task
  @doc "Checks every package in the lock file, so all of them must be fetched."
  @spec run([String.t()]) :: :ok
  def run([]) do
    # The lock file, not the dependencies directory: CI restores that one from a cache, which
    # keeps packages the project no longer uses.
    # Mix writes it with quoted keys, which the parser warns about.
    {lock, _bindings} =
      "mix.lock"
      |> File.read!()
      |> Code.string_to_quoted!(emit_warnings: false)
      |> Code.eval_quoted()

    {packages, unchecked} = Enum.split_with(lock, fn {_name, entry} -> elem(entry, 0) == :hex end)

    if unchecked != [],
      do: Mix.shell().info("Not from Hex, not checked: #{Enum.map_join(unchecked, ", ", &elem(&1, 0))}")

    refused =
      for {name, _entry} <- packages, license <- licenses(name), refused?(license) do
        "  #{name}: #{license}"
      end

    if refused != [] do
      Mix.raise("""
      Hex packages with a licence of the GPL family or SSPL:
      #{Enum.join(refused, "\n")}
      Use another package, or except this one in #{Path.relative_to_cwd(__ENV__.file)}.
      """)
    end

    Mix.shell().info("The licences of #{length(packages)} Hex packages are accepted.")
  end

  defp licenses(name) do
    path = Path.join([Mix.Project.deps_path(), to_string(name), "hex_metadata.config"])

    with {:ok, metadata} <- :file.consult(path),
         {"licenses", licenses} <- List.keyfind(metadata, "licenses", 0) do
      licenses
    else
      _missing -> Mix.raise("No licences of #{name} in #{path}. Run `mix deps.get`.")
    end
  end

  # The names are free text in many packages ("GNU Lesser GPL, Version 3"), so the lesser
  # licences are taken out before the search for the family they share a name with.
  defp refused?(license), do: license |> String.replace(@lesser, "") |> String.match?(@refused)
end
