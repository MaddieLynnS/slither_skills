defmodule SlitherSkills.SnakeArena.PlayerSupervisor do
  @moduledoc "Placeholder dynamic supervisor for one room's players and bots."

  use DynamicSupervisor

  alias SlitherSkills.SnakeArena.BotPlayer
  alias SlitherSkills.SnakeArena.HumanPlayer
  alias SlitherSkills.SnakeArena.Registry, as: RoomRegistry

  @doc false
  def start_link(opts) do
    case DynamicSupervisor.start_link(__MODULE__, opts) do
      {:ok, supervisor} = result ->
        initialize_bots(supervisor, opts)
        result

      result ->
        result
    end
  end

  @impl true
  def init(_opts) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  @doc "Starts a bot player under this room's player supervisor."
  @spec start_bot(pid(), keyword()) :: DynamicSupervisor.on_start_child()
  def start_bot(supervisor, opts) do
    DynamicSupervisor.start_child(supervisor, {BotPlayer, opts})
  end

  @doc "Starts a human player under this room's player supervisor."
  @spec start_human(pid(), keyword()) :: DynamicSupervisor.on_start_child()
  def start_human(supervisor, opts) do
    DynamicSupervisor.start_child(supervisor, {HumanPlayer, opts})
  end

  @doc "Stops a player process managed by this supervisor."
  @spec stop_player(pid(), pid()) :: :ok | {:error, :not_found}
  def stop_player(supervisor, player_pid) do
    DynamicSupervisor.terminate_child(supervisor, player_pid)
  end

  defp initialize_bots(supervisor, opts) do
    case Keyword.fetch(opts, :room_id) do
      :error ->
        :ok

      {:ok, room_id} ->
        {:ok, game_pid} = RoomRegistry.lookup(room_id)
        count = Keyword.get(opts, :bot_count, 5)
        seed = Keyword.get(opts, :seed, :erlang.unique_integer([:positive]))

        if count > 0 do
          Enum.each(1..count, fn number ->
            start_bot(supervisor,
              room_id: room_id,
              player_id: {:bot, number},
              game_pid: game_pid,
              seed: bot_seed(seed, number)
            )
          end)
        end
    end
  end

  defp bot_seed(seed, number) when is_integer(seed), do: seed + number
  defp bot_seed(seed, number), do: :erlang.phash2({seed, number})
end
