defmodule Firmowid.ObanWiringTest do
  @moduledoc false

  # Tests run Oban with `testing: :inline` (config/test.exs), which starts no queue and no plugin.
  # A worker on a queue the configuration lacks therefore passes every test, and in production
  # its jobs stay `available` and never run. These tests read the queues and the
  # crontab of config/config.exs, which production uses.
  use ExUnit.Case, async: true

  alias Oban.Plugins.Cron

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

  # Signals choose their queue where they are declared, not in a worker, and the application
  # starts with `require?: false`, so nothing else notices a missing one.
  test "the queue of every AshOban trigger and signal is configured", %{config: config} do
    assert :firmowid
           |> Application.fetch_env!(:ash_domains)
           |> AshOban.config(config, require?: true)
  end

  test "every cron entry runs a worker", %{config: config, workers: workers} do
    {Cron, options} =
      List.keyfind(Keyword.fetch!(config, :plugins), Cron, 0)

    scheduled = options |> Keyword.fetch!(:crontab) |> Enum.map(&elem(&1, 1))

    assert scheduled != []
    assert Enum.reject(scheduled, &List.keymember?(workers, &1, 0)) == []
  end
end
