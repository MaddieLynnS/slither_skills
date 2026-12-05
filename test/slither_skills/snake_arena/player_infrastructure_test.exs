defmodule SlitherSkills.SnakeArena.PlayerInfrastructureTest do
  use ExUnit.Case, async: false

  alias SlitherSkills.SnakeArena.PlayerRegistry
  alias SlitherSkills.SnakeArena.PlayerSupervisor
  alias SlitherSkills.SnakeArena.GameServer
  alias SlitherSkills.SnakeArena.HumanPlayer
  alias SlitherSkills.SnakeArena.Snake

  test "starts and looks up a bot within a room" do
    supervisor = start_supervised!({PlayerSupervisor, []})
    room_id = {:player_test, make_ref()}
    player_id = {:bot, 1}

    {:ok, game_pid} =
      GameServer.start_link(
        room_id: room_id,
        room_supervisor: self(),
        tick_interval: 60_000,
        game_opts: [fruit_count: 0]
      )

    on_exit(fn -> stop_if_started(game_pid) end)

    {:ok, player_pid} =
      PlayerSupervisor.start_bot(supervisor,
        room_id: room_id,
        player_id: player_id,
        game_pid: game_pid,
        seed: 1
      )

    assert PlayerRegistry.lookup(room_id, player_id) == {:ok, player_pid}
    ref = Process.monitor(player_pid)
    assert :ok = PlayerSupervisor.stop_player(supervisor, player_pid)
    assert_receive {:DOWN, ^ref, :process, ^player_pid, _reason}
    assert await_player(room_id, player_id, 20) == :error
  end

  test "player IDs may repeat across rooms" do
    supervisor = start_supervised!({PlayerSupervisor, []})
    player_id = {:bot, 1}
    first_room = {:player_test, make_ref()}
    second_room = {:player_test, make_ref()}

    {:ok, first_game} =
      GameServer.start_link(
        room_id: first_room,
        room_supervisor: self(),
        tick_interval: 60_000,
        game_opts: [fruit_count: 0]
      )

    {:ok, second_game} =
      GameServer.start_link(
        room_id: second_room,
        room_supervisor: self(),
        tick_interval: 60_000,
        game_opts: [fruit_count: 0]
      )

    on_exit(fn -> stop_if_started(first_game) end)
    on_exit(fn -> stop_if_started(second_game) end)

    {:ok, first_pid} =
      PlayerSupervisor.start_bot(supervisor,
        room_id: first_room,
        player_id: player_id,
        game_pid: first_game,
        seed: 1
      )

    {:ok, second_pid} =
      PlayerSupervisor.start_bot(supervisor,
        room_id: second_room,
        player_id: player_id,
        game_pid: second_game,
        seed: 2
      )

    assert first_pid != second_pid
    assert PlayerRegistry.lookup(first_room, player_id) == {:ok, first_pid}
    assert PlayerRegistry.lookup(second_room, player_id) == {:ok, second_pid}
  end

  test "a human player forwards directions and can rejoin after death" do
    supervisor = start_supervised!({PlayerSupervisor, []})
    room_id = {:human_player_test, make_ref()}
    player_id = {:human, make_ref()}

    {:ok, game_pid} =
      GameServer.start_link(
        room_id: room_id,
        room_supervisor: self(),
        tick_interval: 60_000,
        game_opts: [fruit_count: 0]
      )

    on_exit(fn -> stop_if_started(game_pid) end)

    {:ok, player_pid} =
      PlayerSupervisor.start_human(supervisor,
        room_id: room_id,
        player_id: player_id,
        game_pid: game_pid
      )

    assert PlayerRegistry.lookup(room_id, player_id) == {:ok, player_pid}
    assert :ok = HumanPlayer.direction(player_pid, :up)

    assert await_game_direction(game_pid, player_id, :up, 20) == :ok

    :sys.replace_state(game_pid, fn state ->
      snake = state.game.snakes[player_id]
      dead_snake = %{snake | status: :dead}
      %{state | game: %{state.game | snakes: Map.put(state.game.snakes, player_id, dead_snake)}}
    end)

    assert :ok = HumanPlayer.rejoin(player_pid)
    {:ok, game_state} = await_game_state(game_pid, player_id, 20)
    assert %Snake{status: :alive, body: body} = game_state.snakes[player_id]
    assert length(body) == Snake.base_length()
  end

  defp stop_if_started(pid) do
    try do
      GenServer.stop(pid, :normal)
    catch
      :exit, _reason -> :ok
    end
  end

  defp await_player(_room_id, _player_id, 0), do: :found

  defp await_player(room_id, player_id, attempts) do
    case PlayerRegistry.lookup(room_id, player_id) do
      :error ->
        :error

      {:ok, _pid} ->
        receive do
        after
          10 -> await_player(room_id, player_id, attempts - 1)
        end
    end
  end

  defp await_game_direction(_game_pid, _player_id, _direction, 0), do: :error

  defp await_game_direction(game_pid, player_id, direction, attempts) do
    state = :sys.get_state(game_pid)

    if state.directions[player_id] == direction do
      :ok
    else
      receive do
      after
        10 -> await_game_direction(game_pid, player_id, direction, attempts - 1)
      end
    end
  end

  defp await_game_state(_game_pid, _player_id, 0), do: :error

  defp await_game_state(game_pid, player_id, attempts) do
    state = :sys.get_state(game_pid)

    if match?(%Snake{status: :alive}, state.game.snakes[player_id]) do
      {:ok, state.game}
    else
      receive do
      after
        10 -> await_game_state(game_pid, player_id, attempts - 1)
      end
    end
  end
end
