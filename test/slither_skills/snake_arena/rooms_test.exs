defmodule SlitherSkills.SnakeArena.RoomsTest do
  use ExUnit.Case, async: false

  alias SlitherSkills.SnakeArena.Game
  alias SlitherSkills.SnakeArena.GameServer
  alias SlitherSkills.SnakeArena.PlayerRegistry
  alias SlitherSkills.SnakeArena.PlayerSupervisor
  alias SlitherSkills.SnakeArena.Registry
  alias SlitherSkills.SnakeArena.Rooms
  alias SlitherSkills.SnakeArena.Snake

  setup do
    room_id = {:rooms_test, make_ref()}
    on_exit(fn -> Rooms.stop(room_id) end)
    {:ok, room_id: room_id}
  end

  test "starts a room and registers its game process", %{room_id: room_id} do
    {:ok, room_supervisor} =
      Rooms.start(room_id, bot_count: 0, tick_interval: 60_000, game_opts: [fruit_count: 0])

    {:ok, game_pid} = Rooms.lookup(room_id)

    assert is_pid(room_supervisor)
    assert is_pid(game_pid)
    assert GenServer.call(game_pid, :state) == %Game{fruit_count: 0}

    children = Supervisor.which_children(room_supervisor)

    assert Enum.any?(children, fn
             {GameServer, _pid, :worker, _modules} -> true
             _ -> false
           end)

    assert Enum.any?(children, fn
             {PlayerSupervisor, _pid, :supervisor, _modules} ->
               true

             _ ->
               false
           end)

    assert {:ok, %Game{fruit_count: 0}} = Rooms.state(room_id)
  end

  test "state returns not found for a missing room" do
    assert Rooms.state({:missing_room, make_ref()}) == {:error, :not_found}
  end

  test "joinable rooms exclude finished rooms", %{room_id: room_id} do
    {:ok, _waiting_supervisor} =
      Rooms.start(room_id, bot_count: 0, tick_interval: 60_000, game_opts: [fruit_count: 0])

    finished_id = {:finished_room, make_ref()}
    on_exit(fn -> Rooms.stop(finished_id) end)

    {:ok, _finished_supervisor} =
      Rooms.start(finished_id, bot_count: 0, tick_interval: 60_000, game_opts: [fruit_count: 0])

    assert :ok = Rooms.stop(finished_id)
    assert Enum.any?(Rooms.joinable(), &(&1.id == room_id))
    refute Enum.any?(Rooms.joinable(), &(&1.id == finished_id))
  end

  test "creates generated rooms, lists them, and publishes tick updates" do
    {:ok, generated_id, _room_supervisor} =
      Rooms.create(
        bot_count: 1,
        tick_interval: 60_000,
        game_opts: [fruit_count: 0]
      )

    on_exit(fn -> Rooms.stop(generated_id) end)
    Phoenix.PubSub.subscribe(SlitherSkills.PubSub, Registry.topic(generated_id))
    assert is_binary(generated_id)
    assert String.starts_with?(generated_id, "room-")
    assert {:ok, _game_pid} = Rooms.lookup(generated_id)
    assert Enum.any?(Rooms.list(), &(&1.id == generated_id))

    {:ok, game_pid} = Rooms.lookup(generated_id)
    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)

    assert_receive {:game_updated, %{tick: 1}}
  end

  test "stopping a room publishes and retains its finished state", %{room_id: room_id} do
    {:ok, _room_supervisor} =
      Rooms.start(room_id, bot_count: 0, tick_interval: 60_000, game_opts: [fruit_count: 0])

    Phoenix.PubSub.subscribe(SlitherSkills.PubSub, Registry.topic(room_id))
    assert :ok = Rooms.stop(room_id)
    assert {:ok, %{status: :finished}} = Rooms.state(room_id)
    assert_receive {:game_updated, %{status: :finished}}
  end

  test "duplicate room IDs are rejected", %{room_id: room_id} do
    assert {:ok, _room_supervisor} = Rooms.start(room_id, game_opts: [fruit_count: 0])
    assert {:error, _reason} = Rooms.start(room_id, game_opts: [fruit_count: 0])
    assert {:ok, _game_pid} = Rooms.lookup(room_id)
  end

  test "a room restart restarts its game and player siblings", %{room_id: room_id} do
    {:ok, room_supervisor} = Rooms.start(room_id, game_opts: [fruit_count: 0])
    {:ok, old_game_pid} = Rooms.lookup(room_id)
    old_player_pid = child_pid(room_supervisor, PlayerSupervisor)
    game_ref = Process.monitor(old_game_pid)
    player_ref = Process.monitor(old_player_pid)

    Process.exit(old_game_pid, :kill)

    assert_receive {:DOWN, ^game_ref, :process, ^old_game_pid, _reason}
    assert_receive {:DOWN, ^player_ref, :process, ^old_player_pid, _reason}
    _ = :sys.get_state(room_supervisor)

    {:ok, new_game_pid} = Rooms.lookup(room_id)
    new_player_pid = child_pid(room_supervisor, PlayerSupervisor)
    assert new_game_pid != old_game_pid
    assert new_player_pid != old_player_pid
  end

  test "one room can be restarted while another remains available", %{room_id: first_id} do
    second_id = {:rooms_test_second, make_ref()}
    on_exit(fn -> Rooms.stop(second_id) end)

    {:ok, first_supervisor} = Rooms.start(first_id, game_opts: [fruit_count: 0])
    {:ok, first_game} = Rooms.lookup(first_id)
    {:ok, _second_supervisor} = Rooms.start(second_id, game_opts: [fruit_count: 0])
    {:ok, second_game} = Rooms.lookup(second_id)
    second_state = GenServer.call(second_game, :state)

    Process.exit(first_game, :kill)
    _ = :sys.get_state(first_supervisor)

    assert {:ok, _new_first_game} = await_lookup(first_id)
    assert GenServer.call(second_game, :state) == second_state
  end

  test "a game server starts five bots and advances on its tick message", %{room_id: room_id} do
    {:ok, _room_supervisor} =
      Rooms.start(room_id, tick_interval: 60_000, game_opts: [fruit_count: 0])

    {:ok, game_pid} = Rooms.lookup(room_id)
    initial = GenServer.call(game_pid, :state)
    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)
    updated = GenServer.call(game_pid, :state)

    assert map_size(initial.snakes) == 5
    assert initial.status == :running
    assert updated.tick == 1
  end

  test "a human-created room waits for the creator's first safe direction", %{
    room_id: room_id
  } do
    creator_id = {:human, make_ref()}

    {:ok, _room_supervisor} =
      Rooms.start(
        room_id,
        bot_count: 1,
        tick_interval: 60_000,
        wait_for_human: true,
        starter_player_id: creator_id,
        game_opts: [fruit_count: 0]
      )

    {:ok, game_pid} = Rooms.lookup(room_id)
    assert :ok = GenServer.call(game_pid, {:player_join, creator_id, self()})
    initial = GenServer.call(game_pid, :state)

    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)
    assert GenServer.call(game_pid, :state).tick == initial.tick

    safe_direction = hd(Game.safe_directions(initial, initial.snakes[creator_id]))
    GenServer.cast(game_pid, {:direction, creator_id, safe_direction})
    _ = :sys.get_state(game_pid)
    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)

    assert GenServer.call(game_pid, :state).tick == initial.tick + 1
  end

  test "a human joining a running room stays still until giving a direction", %{
    room_id: room_id
  } do
    human_id = {:human, make_ref()}

    {:ok, _room_supervisor} =
      Rooms.start(room_id, bot_count: 1, tick_interval: 60_000, game_opts: [fruit_count: 0])

    {:ok, game_pid} = Rooms.lookup(room_id)
    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)

    assert :ok = GenServer.call(game_pid, {:player_join, human_id, self(), :human})
    before_input = GenServer.call(game_pid, :state).snakes[human_id].body

    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)
    assert GenServer.call(game_pid, :state).snakes[human_id].body == before_input

    state = GenServer.call(game_pid, :state)
    direction = hd(Game.safe_directions(state, state.snakes[human_id]))
    GenServer.cast(game_pid, {:direction, human_id, direction})
    _ = :sys.get_state(game_pid)
    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)

    refute GenServer.call(game_pid, :state).snakes[human_id].body == before_input
  end

  test "a bot joins the game through PlayerSupervisor", %{room_id: room_id} do
    {:ok, _room_supervisor} =
      Rooms.start(room_id, bot_count: 1, tick_interval: 60_000, game_opts: [fruit_count: 0])

    {:ok, state} = Rooms.state(room_id)
    assert Map.has_key?(state.snakes, {:bot, 1})
    assert {:ok, _player_pid} = PlayerRegistry.lookup(room_id, {:bot, 1})
  end

  test "an asynchronous direction cast affects the next tick", %{room_id: room_id} do
    {:ok, _room_supervisor} =
      Rooms.start(room_id, bot_count: 1, tick_interval: 60_000, game_opts: [fruit_count: 0])

    {:ok, game_pid} = Rooms.lookup(room_id)
    {:ok, state} = Rooms.state(room_id)
    player_id = {:bot, 1}
    snake = state.snakes[player_id]
    direction = hd(Game.safe_directions(state, snake))

    GenServer.cast(game_pid, {:direction, player_id, direction})
    _ = :sys.get_state(game_pid)
    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)

    {:ok, updated} = Rooms.state(room_id)
    assert updated.snakes[player_id].direction == direction
  end

  test "removing a player marks its snake dead and the next tick removes it", %{
    room_id: room_id
  } do
    {:ok, room_supervisor} =
      Rooms.start(room_id, bot_count: 1, tick_interval: 60_000, game_opts: [fruit_count: 0])

    player_supervisor = child_pid(room_supervisor, PlayerSupervisor)
    {:ok, player_pid} = PlayerRegistry.lookup(room_id, {:bot, 1})
    player_ref = Process.monitor(player_pid)
    assert :ok = PlayerSupervisor.stop_player(player_supervisor, player_pid)
    assert_receive {:DOWN, ^player_ref, :process, ^player_pid, _reason}
    assert await_player(room_id, {:bot, 1}, 20) == :error

    {:ok, dead_state} = await_snake_status(room_id, {:bot, 1}, :dead, 20)
    assert dead_state.snakes[{:bot, 1}].status == :dead

    {:ok, game_pid} = Rooms.lookup(room_id)
    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)
    {:ok, cleaned_state} = Rooms.state(room_id)
    refute Map.has_key?(cleaned_state.snakes, {:bot, 1})
  end

  test "a crashed bot is restarted while another bot remains available", %{
    room_id: room_id
  } do
    {:ok, _room_supervisor} =
      Rooms.start(room_id, bot_count: 2, tick_interval: 60_000, game_opts: [fruit_count: 0])

    {:ok, old_bot} = PlayerRegistry.lookup(room_id, {:bot, 1})
    {:ok, other_bot} = PlayerRegistry.lookup(room_id, {:bot, 2})
    bot_ref = Process.monitor(old_bot)
    Process.exit(old_bot, :kill)
    assert_receive {:DOWN, ^bot_ref, :process, ^old_bot, :killed}

    {:ok, new_bot} = await_new_player(room_id, {:bot, 1}, old_bot, 50)
    assert new_bot != old_bot
    assert PlayerRegistry.lookup(room_id, {:bot, 2}) == {:ok, other_bot}
  end

  test "rooms advance independently", %{room_id: first_id} do
    second_id = {:rooms_test_independent, make_ref()}
    on_exit(fn -> Rooms.stop(second_id) end)

    {:ok, _first_supervisor} = Rooms.start(first_id, tick_interval: 60_000)
    {:ok, first_game} = Rooms.lookup(first_id)
    {:ok, _second_supervisor} = Rooms.start(second_id, tick_interval: 60_000)
    {:ok, second_game} = Rooms.lookup(second_id)

    send(first_game, :tick)
    _ = :sys.get_state(first_game)

    assert GenServer.call(first_game, :state).tick == 1
    assert GenServer.call(second_game, :state).tick == 0
  end

  test "a finished room shuts down after its configurable timeout", %{room_id: room_id} do
    {:ok, _room_supervisor} =
      Rooms.start(
        room_id,
        bot_count: 0,
        tick_interval: 60_000,
        finished_timeout: 1_000,
        game_opts: [
          width: 5,
          height: 5,
          fruit_count: 0,
          snakes: %{
            :test_snake => %Snake{
              id: :test_snake,
              body: [{1, 2}, {2, 2}, {3, 2}],
              direction: :left,
              color: :red
            }
          }
        ]
      )

    {:ok, game_pid} = Rooms.lookup(room_id)

    {finished_state, _attempts} =
      Enum.reduce_while(1..1_000, {nil, 0}, fn attempt, {_state, _count} ->
        send(game_pid, :tick)
        _ = :sys.get_state(game_pid)
        state = GenServer.call(game_pid, :state)

        if state.status == :finished do
          {:halt, {state, attempt}}
        else
          {:cont, {state, attempt}}
        end
      end)

    assert finished_state.status == :finished
    assert await_room(room_id, 200) == :error
  end

  test "respawns a bot while a human snake remains alive", %{room_id: room_id} do
    human_id = {:human, make_ref()}

    {:ok, _room_supervisor} =
      Rooms.start(
        room_id,
        bot_count: 1,
        tick_interval: 60_000,
        bot_respawn_interval: 20,
        finished_timeout: 60_000,
        game_opts: [fruit_count: 0]
      )

    {:ok, game_pid} = Rooms.lookup(room_id)
    assert :ok = GenServer.call(game_pid, {:player_join, human_id, self(), :human})
    state = :sys.get_state(game_pid)
    bot_id = Enum.find_value(state.player_types, fn {id, :bot} -> id end)

    :sys.replace_state(game_pid, fn current ->
      dead_bot = %{current.game.snakes[bot_id] | status: :dead}

      human = %{
        current.game.snakes[human_id]
        | body: [{10, 10}, {9, 10}, {8, 10}],
          direction: :right
      }

      snakes =
        current.game.snakes
        |> Map.put(bot_id, dead_bot)
        |> Map.put(human_id, human)

      game = %{current.game | snakes: snakes}
      %{current | game: game}
    end)

    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)
    assert await_respawn(game_pid, 30) == :ok
  end

  test "adds bots periodically while a human snake remains alive", %{room_id: room_id} do
    human_id = {:human, make_ref()}

    {:ok, _room_supervisor} =
      Rooms.start(
        room_id,
        bot_count: 1,
        tick_interval: 60_000,
        bot_respawn_interval: 20,
        finished_timeout: 60_000,
        game_opts: [fruit_count: 0]
      )

    {:ok, game_pid} = Rooms.lookup(room_id)
    assert :ok = GenServer.call(game_pid, {:player_join, human_id, self(), :human})

    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)

    assert await_bot_count(game_pid, 2, 30) == :ok
    assert await_bot_count(game_pid, 3, 30) == :ok
  end

  test "does not respawn bots after the human snake dies", %{room_id: room_id} do
    human_id = {:human, make_ref()}

    {:ok, _room_supervisor} =
      Rooms.start(
        room_id,
        bot_count: 1,
        tick_interval: 60_000,
        bot_respawn_interval: 20,
        finished_timeout: 60_000,
        game_opts: [fruit_count: 0]
      )

    {:ok, game_pid} = Rooms.lookup(room_id)
    assert :ok = GenServer.call(game_pid, {:player_join, human_id, self(), :human})
    state = :sys.get_state(game_pid)
    bot_id = Enum.find_value(state.player_types, fn {id, :bot} -> id end)

    :sys.replace_state(game_pid, fn current ->
      snakes =
        current.game.snakes
        |> Map.update!(bot_id, &%{&1 | status: :dead})
        |> Map.update!(human_id, &%{&1 | status: :dead})

      %{current | game: %{current.game | snakes: snakes}}
    end)

    send(game_pid, :tick)
    _ = :sys.get_state(game_pid)
    assert await_respawn(game_pid, 10) == :error
  end

  defp child_pid(supervisor, child_module) do
    {^child_module, pid, _type, _modules} =
      Enum.find(Supervisor.which_children(supervisor), fn {id, _pid, _type, _modules} ->
        id == child_module
      end)

    pid
  end

  defp await_lookup(room_id, attempts \\ 20)

  defp await_lookup(_room_id, 0), do: :error

  defp await_lookup(room_id, attempts) do
    case Rooms.lookup(room_id) do
      {:ok, _pid} = result ->
        result

      :error ->
        receive do
        after
          10 -> await_lookup(room_id, attempts - 1)
        end
    end
  end

  defp await_room(room_id, attempts) when attempts > 0 do
    case Rooms.lookup(room_id) do
      :error ->
        :error

      {:ok, _pid} ->
        receive do
        after
          10 -> await_room(room_id, attempts - 1)
        end
    end
  end

  defp await_room(_room_id, 0), do: :found

  defp await_player(room_id, player_id, attempts) when attempts > 0 do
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

  defp await_player(_room_id, _player_id, 0), do: :found

  defp await_new_player(room_id, player_id, old_pid, attempts) when attempts > 0 do
    case PlayerRegistry.lookup(room_id, player_id) do
      {:ok, pid} when pid != old_pid ->
        {:ok, pid}

      _ ->
        receive do
        after
          10 -> await_new_player(room_id, player_id, old_pid, attempts - 1)
        end
    end
  end

  defp await_new_player(_room_id, _player_id, _old_pid, 0), do: :error

  defp await_snake_status(room_id, player_id, status, attempts) when attempts > 0 do
    case Rooms.state(room_id) do
      {:ok, %{snakes: %{^player_id => %{status: ^status}}} = state} ->
        {:ok, state}

      _ ->
        receive do
        after
          10 -> await_snake_status(room_id, player_id, status, attempts - 1)
        end
    end
  end

  defp await_snake_status(_room_id, _player_id, _status, 0), do: :error

  defp await_respawn(_game_pid, 0), do: :error

  defp await_respawn(game_pid, attempts) do
    state = :sys.get_state(game_pid)

    if Enum.any?(state.player_types, fn
         {{:bot, :respawn, _number}, :bot} -> true
         _ -> false
       end) do
      :ok
    else
      receive do
      after
        10 -> await_respawn(game_pid, attempts - 1)
      end
    end
  end

  defp await_bot_count(_game_pid, _count, 0), do: :error

  defp await_bot_count(game_pid, count, attempts) do
    state = :sys.get_state(game_pid)

    bot_count =
      Enum.count(state.player_types, fn {_id, player_type} ->
        player_type == :bot
      end)

    if bot_count >= count do
      :ok
    else
      receive do
      after
        10 -> await_bot_count(game_pid, count, attempts - 1)
      end
    end
  end
end
