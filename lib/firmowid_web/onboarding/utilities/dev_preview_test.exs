defmodule FirmowidWeb.Onboarding.Utilities.DevPreviewTest do
  use ExUnit.Case, async: false

  alias FirmowidWeb.Onboarding.Utilities.DevPreview

  setup do
    previous = Application.get_env(:firmowid, :environment)
    on_exit(fn -> Application.put_env(:firmowid, :environment, previous) end)
  end

  test "the previews of the steps exist in development" do
    Application.put_env(:firmowid, :environment, :dev)

    assert %{lookup: :found} = DevPreview.forced_state(%{"stan" => "znaleziony"})
    assert %{ksef_state: :none} = DevPreview.ksef_draft(%{"stan" => "pusty"})
    assert %{ksef_state: :connecting} = DevPreview.ksef_draft(%{"stan" => "laczenie"})
    assert %{ksef_state: :failed} = DevPreview.ksef_draft(%{"stan" => "blad"})
    assert %{ksef_state: :connected} = DevPreview.ksef_draft(%{"stan" => "polaczono"})

    for stan <- ~w(gotowa bez-ksef bez-banku bez-obu ksef-laczy bank-laczy oba-lacza) do
      assert %{connections: %{ksef: _ksef, bank: _bank}} = DevPreview.ready(%{"stan" => stan})
    end
  end

  test "in production the parameter does nothing" do
    for environment <- [:prod, :test] do
      Application.put_env(:firmowid, :environment, environment)

      assert DevPreview.forced_state(%{"stan" => "znaleziony"}) == %{}
      assert DevPreview.ksef_draft(%{"stan" => "laczenie"}) == nil
      assert DevPreview.ksef_draft(%{"stan" => "pusty"}) == nil
      assert DevPreview.ksef_draft(%{"stan" => "polaczono"}) == nil
      assert DevPreview.ready(%{"stan" => "gotowa"}) == nil
      assert DevPreview.ready(%{"stan" => "ksef-laczy"}) == nil
    end
  end
end
