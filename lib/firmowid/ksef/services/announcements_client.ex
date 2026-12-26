defmodule Firmowid.Ksef.Services.AnnouncementsClient do
  @moduledoc """
  Reads what the Ministry of Finance announced about KSeF failures and maintenance (art. 106ne of
  the VAT Act) from its public status service, which needs no key.

  The service says nothing about disruptions the Ministry did not announce. It keeps a message for
  30 days after the event ended. Contract: https://github.com/CIRFMF/ksef-latarnia
  """

  require Logger

  @typedoc "One failure or maintenance; `end` is nil until the end of a failure is announced."
  @type event :: %{
          kind: :maintenance | :failure | :total_failure,
          title: String.t(),
          text: String.t(),
          start: DateTime.t(),
          end: DateTime.t() | nil,
          announced_at: DateTime.t()
        }

  @kinds %{
    "MAINTENANCE" => :maintenance,
    "FAILURE" => :failure,
    "TOTAL_FAILURE" => :total_failure
  }

  @doc """
  Returns the announced events from the earliest start. The answer, also that the service did not
  give one, is kept for a minute for the whole node, so many people asking during an outage send
  one request.
  """
  @spec list_events() :: {:ok, [event()]} | {:error, :unavailable}
  def list_events do
    case Cachex.fetch(:ksef, :announcements, fn ->
           {:commit, request(), expire: to_timeout(minute: 1)}
         end) do
      # The request crashed, for example on a message this module does not know.
      {:error, reason} -> unavailable(reason)
      {_kept_or_not, answer} -> answer
    end
  end

  defp request do
    options =
      Keyword.merge(
        [
          url: "https://api-latarnia.ksef.mf.gov.pl/messages",
          connect_options: [timeout: to_timeout(second: 3)],
          receive_timeout: to_timeout(second: 5),
          retry: false
        ],
        Application.get_env(:firmowid, :ksef_announcements_request_options, [])
      )

    case Req.get(options) do
      {:ok, %{status: 200, body: messages}} when is_list(messages) -> {:ok, events(messages)}
      {:ok, %{status: status}} -> unavailable("HTTP #{status}")
      {:error, reason} -> unavailable(reason)
    end
  end

  defp unavailable(reason) do
    Logger.warning("KSeF announcements are unavailable: #{inspect(reason)}")
    {:error, :unavailable}
  end

  @doc "Joins the messages of the service into events: the start and the end of a failure are two messages."
  @spec events([map()]) :: [event()]
  def events(messages) do
    messages
    |> Enum.group_by(& &1["eventId"])
    |> Enum.map(fn {_event_id, messages} -> event(messages) end)
    |> Enum.sort_by(& &1.start, DateTime)
  end

  defp event(messages) do
    [newest | _older] =
      messages =
      Enum.sort_by(messages, &{DateTime.to_unix(time(&1["published"])), &1["version"]}, :desc)

    %{
      kind: Map.fetch!(@kinds, newest["category"]),
      title: newest["title"],
      text: newest["text"],
      start: time(newest["start"]),
      end: Enum.find_value(messages, &(&1["end"] && time(&1["end"]))),
      announced_at: messages |> List.last() |> Map.fetch!("published") |> time()
    }
  end

  defp time(value) do
    {:ok, time, _offset} = DateTime.from_iso8601(value)
    time
  end
end
