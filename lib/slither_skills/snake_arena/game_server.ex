defmodule SlitherSkills.SnakeArena.GameServer do
  @moduledoc """
  GenServer for one room's running game.

  The process owns the authoritative game state and coordinates player
  processes. Player processes choose directions; this process applies them on
  the next pure game tick.
  """

  use GenServer

  alias SlitherSkills.SnakeArena.Bots
  alias SlitherSkills.SnakeArena.Colors
  alias SlitherSkills.SnakeArena.Game
  alias SlitherSkills.SnakeArena.Rooms
  alias SlitherSkills.SnakeArena.Registry, as: RoomRegistry
  alias SlitherSkills.SnakeArena.Snake

  @directions [:up, :down, :left, :right]
  @default_tick_interval 200
  @default_bot_respawn_interval 10_000
  @default_finished_timeout 30_000

  @doc false
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  @impl true
  def init(opts) do
    room_id = Keyword.fetch!(opts, :room_id)
    room_supervisor = Keyword.fetch!(opts, :room_supervisor)
    tick_interval = Keyword.get(opts, :tick_interval, @default_tick_interval)
    finished_timeout = Keyword.get(opts, :finished_timeout, @default_finished_timeout)
    bot_respawn_interval = Keyword.get(opts, :bot_respawn_interval, @default_bot_respawn_interval)
    awaiting_first_input = Keyword.get(opts, :wait_for_human, false)
    starter_player_id = Keyword.get(opts, :starter_player_id)
    seed = Keyword.get(opts, :seed, :erlang.unique_integer([:positive]))

    :rand.seed(:exsss, seed_tuple(seed))

    game_opts =
      opts
      |> Keyword.get(:game_opts, [])
      |> Keyword.put(:fruit_picker, &random_fruit_choice/2)

    case Elixir.Registry.register(RoomRegistry, room_id, :room) do
      {:ok, _owner} ->
        game = Game.new(game_opts)
        timer_ref = if awaiting_first_input, do: nil, else: schedule_tick(tick_interval)

        {:ok,
         %{
           room_id: room_id,
           game: game,
           tick_interval: tick_interval,
           timer_ref: timer_ref,
           finished_timeout: finished_timeout,
           finished_timer_ref: nil,
           room_supervisor: room_supervisor,
           players: %{},
           player_refs: %{},
           directions: %{},
           player_types: %{},
           waiting_for_input: MapSet.new(),
           bot_respawn_interval: bot_respawn_interval,
           bot_respawn_timer_ref: nil,
           awaiting_first_input: awaiting_first_input,
           starter_player_id: starter_player_id
         }}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call(:state, _from, state) do
    {:reply, state.game, state}
  end

  @impl true
  def handle_call(:waiting_for_input, _from, state) do
    {:reply, state.waiting_for_input, state}
  end

  @impl true
  def handle_call(:stop, _from, %{game: %{status: :finished}} = state) do
    {:reply, :ok, state}
  end

  @impl true
  def handle_call(:stop, _from, state) do
    cancel_timer(state.timer_ref)
    cancel_timer(state.bot_respawn_timer_ref)
    game = %{state.game | status: :finished}
    broadcast_game(state.room_id, game)
    finished_timer_ref = Process.send_after(self(), :finished_timeout, state.finished_timeout)

    {:reply, :ok,
     %{
       state
       | game: game,
         timer_ref: nil,
         finished_timer_ref: finished_timer_ref,
         bot_respawn_timer_ref: nil,
         directions: %{}
     }}
  end

  @impl true
  def handle_call({:player_join, player_id, player_pid}, from, state) do
    handle_call({:player_join, player_id, player_pid, :bot}, from, state)
  end

  @impl true
  def handle_call({:player_join, player_id, player_pid, player_type}, _from, state) do
    next_state = join_player(state, player_id, player_pid, player_type)
    broadcast_join(state, next_state)
    broadcast_player_waiting(next_state, player_id, player_type)
    {:reply, :ok, next_state}
  end

  @impl true
  def handle_cast({:direction, player_id, direction}, state) do
    if Map.has_key?(state.players, player_id) and direction in @directions do
      state = %{state | directions: Map.put(state.directions, player_id, direction)}
      was_waiting = MapSet.member?(state.waiting_for_input, player_id)
      state = mark_player_ready(state, player_id, direction)

      if was_waiting and not MapSet.member?(state.waiting_for_input, player_id) do
        Phoenix.PubSub.broadcast(
          SlitherSkills.PubSub,
          RoomRegistry.topic(state.room_id),
          {:player_ready, player_id}
        )
      end

      if should_start_after_input?(state, player_id, direction) do
        {:noreply,
         %{state | awaiting_first_input: false, timer_ref: schedule_tick(state.tick_interval)}}
      else
        {:noreply, state}
      end
    else
      {:noreply, state}
    end
  end

  @impl true
  def handle_info({:player_join, player_id, player_pid}, state) do
    handle_info({:player_join, player_id, player_pid, :bot}, state)
  end

  @impl true
  def handle_info({:player_join, player_id, player_pid, player_type}, state) do
    next_state = join_player(state, player_id, player_pid, player_type)
    broadcast_join(state, next_state)
    broadcast_player_waiting(next_state, player_id, player_type)
    {:noreply, next_state}
  end

  @impl true
  def handle_info(:tick, %{awaiting_first_input: true} = state), do: {:noreply, state}

  @impl true
  def handle_info(:tick, state) do
    direction_picker = fn _game, snake, _safe_directions ->
      Map.get(state.directions, snake.id, snake.direction)
    end

    game =
      Game.tick(state.game, direction_picker, &random_fruit_choice/2, state.waiting_for_input)

    broadcast_game(state.room_id, game)
    state = %{state | game: game, directions: %{}} |> maybe_schedule_bot_respawn()

    if game.status == :finished do
      cancel_timer(state.timer_ref)
      finished_timer_ref = Process.send_after(self(), :finished_timeout, state.finished_timeout)

      {:noreply,
       %{
         state
         | game: game,
           timer_ref: nil,
           finished_timer_ref: finished_timer_ref,
           directions: %{},
           bot_respawn_timer_ref: nil
       }}
    else
      timer_ref = schedule_tick(state.tick_interval)
      state = %{state | timer_ref: timer_ref}
      request_player_directions(state)
      {:noreply, state}
    end
  end

  @impl true
  def handle_info(:respawn_bot, state) do
    state = %{state | bot_respawn_timer_ref: nil}

    if human_alive?(state) and state.game.status != :finished do
      bot_id = {:bot, :respawn, :erlang.unique_integer([:positive])}
      room_id = state.room_id
      seed = :erlang.unique_integer([:positive])

      spawn(fn -> Rooms.start_bot(room_id, bot_id, seed) end)
      {:noreply, maybe_schedule_bot_respawn(state)}
    else
      {:noreply, state}
    end
  end

  @impl true
  def handle_info(:finished_timeout, state) do
    _ = Supervisor.stop(state.room_supervisor, :normal)
    {:stop, :normal, state}
  end

  @impl true
  def handle_info({:DOWN, monitor_ref, :process, player_pid, _reason}, state) do
    case Map.pop(state.player_refs, monitor_ref) do
      {nil, _refs} ->
        {:noreply, state}

      {{player_id, ^player_pid}, player_refs} ->
        players = Map.delete(state.players, player_id)
        game = mark_player_dead(state.game, player_id)

        {:noreply,
         %{
           state
           | players: players,
             player_refs: player_refs,
             player_types: Map.delete(state.player_types, player_id),
             waiting_for_input: MapSet.delete(state.waiting_for_input, player_id),
             game: game
         }}

      {_entry, _refs} ->
        {:noreply, state}
    end
  end

  defp add_player_snake(game, player_id, :human) do
    case Map.get(game.snakes, player_id) do
      %Snake{status: :alive} ->
        game

      _ ->
        case Bots.new_human_snake(game, player_id, &random_choice/1) do
          {:ok, snake} -> Game.add_snake(game, snake)
          :error -> game
        end
    end
  end

  defp add_player_snake(game, player_id, _player_type) do
    case Map.get(game.snakes, player_id) do
      %Snake{status: :alive} ->
        game

      _ ->
        case Bots.new_snake(game, player_id, &random_choice/1) do
          {:ok, snake} -> Game.add_snake(game, snake)
          :error -> game
        end
    end
  end

  defp join_player(state, player_id, player_pid, player_type) do
    case Map.get(state.players, player_id) do
      ^player_pid ->
        game = add_player_snake(state.game, player_id, player_type)

        state = %{
          state
          | game: game,
            player_types: Map.put(state.player_types, player_id, player_type),
            waiting_for_input:
              maybe_wait_for_human(state.waiting_for_input, player_id, player_type)
        }

        send_player_request(state, player_id)
        state

      _old_pid ->
        monitor_ref = Process.monitor(player_pid)
        game = add_player_snake(state.game, player_id, player_type)

        state = %{
          state
          | game: game,
            players: Map.put(state.players, player_id, player_pid),
            player_refs: Map.put(state.player_refs, monitor_ref, {player_id, player_pid}),
            player_types: Map.put(state.player_types, player_id, player_type),
            waiting_for_input:
              maybe_wait_for_human(state.waiting_for_input, player_id, player_type)
        }

        send_player_request(state, player_id)
        state
    end
  end

  defp broadcast_join(previous_state, next_state) do
    if previous_state.game != next_state.game do
      broadcast_game(next_state.room_id, next_state.game)
    end
  end

  defp broadcast_player_waiting(_state, _player_id, :bot), do: :ok

  defp broadcast_player_waiting(state, player_id, :human) do
    Phoenix.PubSub.broadcast(
      SlitherSkills.PubSub,
      RoomRegistry.topic(state.room_id),
      {:player_waiting, player_id}
    )
  end

  defp should_start_after_input?(state, player_id, direction) do
    state.awaiting_first_input and
      player_id == state.starter_player_id and
      case Map.get(state.game.snakes, player_id) do
        %Snake{} = snake -> direction in Game.safe_directions(state.game, snake)
        nil -> false
      end
  end

  defp mark_player_ready(state, player_id, direction) do
    if MapSet.member?(state.waiting_for_input, player_id) and
         safe_direction?(state, player_id, direction) do
      %{state | waiting_for_input: MapSet.delete(state.waiting_for_input, player_id)}
    else
      state
    end
  end

  defp safe_direction?(state, player_id, direction) do
    case Map.get(state.game.snakes, player_id) do
      %Snake{} = snake -> direction in Game.safe_directions(state.game, snake)
      nil -> false
    end
  end

  defp maybe_wait_for_human(waiting_for_input, player_id, :human),
    do: MapSet.put(waiting_for_input, player_id)

  defp maybe_wait_for_human(waiting_for_input, _player_id, _player_type),
    do: waiting_for_input

  defp maybe_schedule_bot_respawn(%{bot_respawn_timer_ref: ref} = state) when not is_nil(ref),
    do: state

  defp maybe_schedule_bot_respawn(state) do
    if human_alive?(state) and state.game.status != :finished do
      %{
        state
        | bot_respawn_timer_ref:
            Process.send_after(self(), :respawn_bot, state.bot_respawn_interval)
      }
    else
      state
    end
  end

  defp human_alive?(state) do
    Enum.any?(state.game.snakes, fn {id, snake} ->
      Map.get(state.player_types, id) == :human and snake.status == :alive
    end)
  end

  defp mark_player_dead(game, player_id) do
    case Map.get(game.snakes, player_id) do
      %Snake{} = snake ->
        %{game | snakes: Map.put(game.snakes, player_id, %{snake | status: :dead})}

      nil ->
        game
    end
  end

  defp request_player_directions(state) do
    Enum.each(state.players, fn {player_id, player_pid} ->
      send_player_request(state, player_id, player_pid)
    end)
  end

  defp send_player_request(state, player_id, player_pid \\ nil) do
    player_pid = player_pid || Map.get(state.players, player_id)

    case Map.get(state.game.snakes, player_id) do
      %Snake{status: :alive} = snake ->
        safe_directions = Game.safe_directions(state.game, snake)
        send(player_pid, {:choose_direction, snake, safe_directions})

      _ ->
        :ok
    end
  end

  defp schedule_tick(interval) when is_integer(interval) and interval >= 0 do
    Process.send_after(self(), :tick, interval)
  end

  defp cancel_timer(nil), do: :ok
  defp cancel_timer(timer_ref), do: Process.cancel_timer(timer_ref)

  defp random_fruit_choice(_fruit_id, []), do: :none

  defp random_fruit_choice(_fruit_id, positions) do
    {random_choice(Colors.all()), random_choice(positions)}
  end

  defp random_choice(choices) do
    Enum.at(choices, :rand.uniform(length(choices)) - 1)
  end

  defp broadcast_game(room_id, game) do
    Phoenix.PubSub.broadcast(
      SlitherSkills.PubSub,
      RoomRegistry.topic(room_id),
      {:game_updated, game}
    )
  end

  defp seed_tuple(seed) when is_integer(seed), do: {seed, seed + 1, seed + 2}
  defp seed_tuple(seed), do: seed
end
