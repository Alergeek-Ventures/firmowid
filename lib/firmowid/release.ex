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
    Firmowid.Migrator.migrate()
  end

  defp load_app do
    Application.load(@app)
  end
end
