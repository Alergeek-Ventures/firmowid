defmodule FirmowidWeb.Timetracker.Api do
  @moduledoc "REST endpoints generated from the time tracking resources."

  use AshJsonApi.Router,
    domains: [Firmowid.Timetracker],
    before_dispatch: {__MODULE__, :put_analytics_source, []}

  @doc "Names the REST API as the analytics source of the session a request creates."
  @spec put_analytics_source(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def put_analytics_source(conn, _route_info) do
    context = Ash.PlugHelpers.get_context(conn) || %{}

    Ash.PlugHelpers.set_context(conn, Map.put(context, :analytics_source, :api))
  end
end
