defmodule Firmowid.Assistant.SkillsTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.AiTools
  alias Firmowid.Assistant.CodeMode
  alias Firmowid.Assistant.Skills

  # What the names of operations and tools start with, as opposed to those of fields.
  @verbs ~w(add archive calculate confirm connect copy create delete disconnect edit forget get link list
            look_up mark preview refuse remove rename restore revoke send set skip_cost skip_sales
            skip_transaction start stop suggest unarchive update wait_for)
  @operation ~r/`((?:#{Enum.join(@verbs, "|")})_[a-z_]+)`/

  test "every operation is explained in a file, and the files name no other" do
    operations = MapSet.new(AiTools.assistant() ++ AiTools.script(), &to_string/1)

    named =
      for skill <- Skills.all(),
          [_match, name] <- Regex.scan(@operation, skill.body),
          into: MapSet.new(),
          do: name

    text = Enum.map_join(Skills.all(), "\n", & &1.body)
    unexplained = Enum.reject(operations, &(text =~ "`#{&1}`"))
    unknown = named |> MapSet.difference(operations) |> MapSet.reject(&(&1 in CodeMode.names()))

    assert unexplained == [], "add these to a file in priv/assistant/skills"
    assert Enum.to_list(unknown) == [], "priv/assistant/skills names operations that do not exist"
  end

  test "the code a file was written from exists" do
    for skill <- Skills.all(), source <- skill.sources do
      assert File.exists?(source),
             "#{skill.name}: #{source} is gone; check the file and its sources"
    end
  end
end
