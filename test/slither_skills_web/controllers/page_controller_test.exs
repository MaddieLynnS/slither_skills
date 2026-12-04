defmodule SlitherSkillsWeb.PageControllerTest do
  use SlitherSkillsWeb.ConnCase

  test "GET / renders the game lobby", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Game Lobby"
    assert conn.resp_body =~ "Create Room"
  end

  test "GET /game/:id renders a missing-room message", %{conn: conn} do
    conn = get(conn, ~p"/game/missing-room")
    assert html_response(conn, 200) =~ "Room not found"
  end
end
