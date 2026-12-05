defmodule SlitherSkills.SnakeArena.HumanPlayer do
  @moduledoc """
  A process representing one human-controlled snake.

  The process owns the player's room connection and forwards accepted direction
  commands to `GameServer`. It does not own movement or collision rules.
  """

  use GenServer

  alias SlitherSkills.SnakeArena.PlayerRegistry

  @directions [:up, :down, :left, :right]

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc "Queues a direction for this human player's next game tick."
  @spec direction(pid(), atom()) :: :ok
  def direction(player_pid, direction), do: GenServer.cast(player_pid, {:direction, direction})

  @doc "Requests a fresh snake for this player after death."
  @spec rejoin(pid()) :: :ok | {:error, term()}
  def rejoin(player_pid), do: GenServer.call(player_pid, :rejoin)

  @impl true
  def init(opts) do
    room_id = Keyword.fetch!(opts, :room_id)
    player_id = Keyword.fetch!(opts, :player_id)
    game_pid = Keyword.fetch!(opts, :game_pid)
    owner = Keyword.get(opts, :owner)

    case Elixir.Registry.register(PlayerRegistry, {room_id, player_id}, :human) do
      {:ok, _owner} ->
        case GenServer.call(game_pid, {:player_join, player_id, self(), :human}) do
          :ok ->
            owner_ref = if is_pid(owner), do: Process.monitor(owner)

            {:ok,
             %{room_id: room_id, player_id: player_id, game_pid: game_pid, owner_ref: owner_ref}}

          reason ->
            {:stop, reason}
        end

      {:error, reason} ->
        {:stop, reason}
    end
  end

  def child_spec(opts) do
    %{
      id: {__MODULE__, Keyword.fetch!(opts, :player_id)},
      start: {__MODULE__, :start_link, [opts]},
      type: :worker,
      restart: :temporary
    }
  end

  @impl true
  def handle_cast({:direction, direction}, state) when direction in @directions do
    GenServer.cast(state.game_pid, {:direction, state.player_id, direction})
    {:noreply, state}
  end

  def handle_cast({:direction, _direction}, state), do: {:noreply, state}

  @impl true
  def handle_info({:choose_direction, _snake, _safe_directions}, state) do
    {:noreply, state}
  end

  @impl true
  def handle_info({:DOWN, owner_ref, :process, _owner, _reason}, %{owner_ref: owner_ref} = state) do
    {:stop, :normal, state}
  end

  @impl true
  def handle_call(:rejoin, _from, state) do
    {:reply, GenServer.call(state.game_pid, {:player_join, state.player_id, self(), :human}),
     state}
  end
end
