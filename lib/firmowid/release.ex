defmodule Firmowid.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.

  Migrations only go up here. The `down` of some does not recreate the table they
  dropped, so reverting them stops halfway and leaves a database that migrates
  neither down nor up.
  """
  @app :firmowid

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    Application.load(@app)
  end
end
