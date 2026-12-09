defmodule SlitherSkillsWeb.PageControllerTest do
  use SlitherSkillsWeb.ConnCase

  test "GET / renders the game lobby", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Player Lobby"
    assert conn.resp_body =~ "Create Game"
  end

  test "GET /game/:id renders a missing-room message", %{conn: conn} do
    conn = get(conn, ~p"/game/missing-room")
    assert html_response(conn, 200) =~ "Game not found"
  end

  test "GET /admin/rooms renders the room management placeholder", %{conn: conn} do
    conn = get(conn, ~p"/admin/rooms")
    assert html_response(conn, 200) =~ "Game Lobby"
    assert conn.resp_body =~ "Create Game"
  end
end
