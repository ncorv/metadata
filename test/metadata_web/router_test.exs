defmodule MetadataWeb.RouterTest do
  use MetadataWeb.ConnCase, async: true

  describe "unknown routes" do
    test "GET an unknown path returns 404", %{conn: conn} do
      conn = get(conn, "/this/does/not/exist")
      assert conn.status == 404
    end

    test "POST an unknown path returns 404", %{conn: conn} do
      conn = post(conn, "/no/such/endpoint")
      assert conn.status == 404
    end
  end

  describe "malformed API requests" do
    test "POST /api/configs with wrong envelope returns 400", %{conn: conn} do
      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/configs", Jason.encode!(%{"wrong_key" => %{}}))

      body = conn.resp_body
      assert conn.status == 400
      assert body =~ "expected"
    end
  end
end
