defmodule FirmowidWeb.Core.EndpointTest do
  use FirmowidWeb.ConnCase, async: true

  test "llms.txt declares UTF-8 so Polish letters survive", %{conn: conn} do
    conn = get(conn, "/llms.txt")

    assert response(conn, 200) =~ "Firmowid"
    assert get_resp_header(conn, "content-type") == ["text/plain; charset=utf-8"]
  end
end
