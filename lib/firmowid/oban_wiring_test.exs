defmodule Firmowid.ObanWiringTest do
  @moduledoc false

  use ExUnit.Case, async: true

  # Tests run Oban with `testing: :inline` (config/test.exs), which starts no queue and no plugin.
  # A worker on a queue the configuration lacks therefore passes every test, and in production
  # its jobs stay `available` and never run. These tests read the configuration production
  # starts with.

  setup_all do
    config = Application.fetch_env!(:firmowid, Oban)
    {:ok, modules} = :application.get_key(:firmowid, :modules)

    workers =
      for module <- modules,
          Code.ensure_loaded?(module),
          function_exported?(module, :__opts__, 0),
          function_exported?(module, :perform, 1) do
        {module, module.__opts__() |> Keyword.get(:queue, :default) |> to_string()}
      end

    %{config: config, workers: workers}
  end

  test "every worker's queue is configured", %{config: config, workers: workers} do
    queues = config |> Keyword.fetch!(:queues) |> Keyword.keys() |> Enum.map(&to_string/1)

    assert workers != []
    assert Enum.reject(workers, fn {_module, queue} -> queue in queues end) == []
  end

  test "every cron entry runs a worker", %{config: config, workers: workers} do
    {Oban.Plugins.Cron, options} = List.keyfind(Keyword.fetch!(config, :plugins), Oban.Plugins.Cron, 0)
    scheduled = options |> Keyword.fetch!(:crontab) |> Enum.map(&elem(&1, 1))

    assert scheduled != []
    assert scheduled -- Enum.map(workers, &elem(&1, 0)) == []
  end

  test "the configuration is valid without the test mode", %{config: config} do
    assert %Oban.Config{} = config |> Keyword.delete(:testing) |> Oban.Config.new()
  end
end
