defmodule Firmowid.Oban.Health do
  @moduledoc """
  Tells `/health` whether every configured queue runs on this node.

  A queue that does not run is an error, so a release that did not start all of them
  fails its deploy. A queue paused on purpose is only named in the answer.
  """

  # A queue answers after the query it is running. Docker gives the whole of /health ten seconds.
  @answer_timeout to_timeout(second: 2)

  @doc "Checks the queues of the Oban instance `name`."
  @spec check(Oban.name()) :: %{status: String.t(), message: String.t()}
  def check(name \\ Oban) do
    case Oban.Registry.lookup(name) do
      {_pid, conf} -> check_queues(conf)
      nil -> %{status: "error", message: "Oban is not running"}
    end
  end

  defp check_queues(conf) do
    states = queue_states(conf)
    paused = for {queue, %{paused: true}} <- states, do: queue
    paused_note = if paused == [], do: "", else: ", paused queues: #{Enum.join(paused, ", ")}"

    case for {queue, nil} <- states, do: queue do
      [] ->
        %{status: "ok", message: "Oban is running" <> paused_note}

      stopped ->
        %{
          status: "error",
          message: "Queues not running: #{Enum.join(stopped, ", ")}" <> paused_note
        }
    end
  end

  defp queue_states(conf) do
    queues = Keyword.keys(conf.queues)

    queues
    |> Task.async_stream(&Oban.check_queue(conf.name, queue: &1),
      max_concurrency: max(length(queues), 1),
      timeout: @answer_timeout,
      on_timeout: :kill_task
    )
    |> Enum.zip_with(queues, fn
      {:ok, state}, queue -> {queue, state}
      {:exit, :timeout}, queue -> {queue, nil}
    end)
  end
end
