defmodule SlitherSkills.SnakeArena.BotPlayer do
  @moduledoc "A process that chooses directions for one bot snake."

  use GenServer

  alias SlitherSkills.SnakeArena.Bots
  alias SlitherSkills.SnakeArena.PlayerRegistry
  alias SlitherSkills.SnakeArena.Snake

  @doc false
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts)
  end

  @impl true
  def init(opts) do
    room_id = Keyword.fetch!(opts, :room_id)
    player_id = Keyword.fetch!(opts, :player_id)
    game_pid = Keyword.fetch!(opts, :game_pid)
    seed = Keyword.get(opts, :seed, :erlang.unique_integer([:positive]))

    :rand.seed(:exsss, seed_tuple(seed))

    case Elixir.Registry.register(PlayerRegistry, {room_id, player_id}, :bot) do
      {:ok, _owner} ->
        case GenServer.call(game_pid, {:player_join, player_id, self(), :bot}) do
          :ok -> {:ok, %{room_id: room_id, player_id: player_id, game_pid: game_pid}}
          reason -> {:stop, reason}
        end

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_info({:choose_direction, %Snake{} = snake, safe_directions}, state) do
    direction = Bots.choose_direction(nil, snake, safe_directions, &random_choice/1)
    GenServer.cast(state.game_pid, {:direction, state.player_id, direction})
    {:noreply, state}
  end

  defp random_choice(choices) do
    Enum.at(choices, :rand.uniform(length(choices)) - 1)
  end

  defp seed_tuple(seed) when is_integer(seed), do: {seed, seed + 1, seed + 2}
  defp seed_tuple(seed), do: seed
end
