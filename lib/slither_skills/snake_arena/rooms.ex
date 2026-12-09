defmodule SlitherSkills.SnakeArena.Rooms do
  @moduledoc "Public room lifecycle operations."

  alias SlitherSkills.SnakeArena.GameSupervisor
  alias SlitherSkills.SnakeArena.Game
  alias SlitherSkills.SnakeArena.GameServer
  alias SlitherSkills.SnakeArena.PlayerSupervisor
  alias SlitherSkills.SnakeArena.Registry
  alias SlitherSkills.SnakeArena.RoomSupervisor

  @doc "Starts a room with the caller-supplied ID."
  @spec start(term(), keyword()) :: DynamicSupervisor.on_start_child()
  def start(room_id, opts \\ []) do
    child_opts = Keyword.put(opts, :room_id, room_id)
    DynamicSupervisor.start_child(GameSupervisor, {RoomSupervisor, child_opts})
  end

  @doc "Creates a room with a generated URL-friendly ID."
  @spec create(keyword()) :: {:ok, term(), pid()} | {:error, term()}
  def create(opts \\ []) do
    room_id = generated_room_id()

    case start(room_id, opts) do
      {:ok, room_pid} -> {:ok, room_id, room_pid}
      {:error, {:already_started, _pid}} -> create(opts)
      error -> error
    end
  end

  @doc "Looks up a room process by its ID."
  @spec lookup(term()) :: {:ok, pid()} | :error
  def lookup(room_id), do: Registry.lookup(room_id)

  @doc "Starts or returns a human player process for a room."
  @spec join_human(term(), term(), pid()) :: {:ok, pid()} | {:error, term()}
  def join_human(room_id, player_id, owner_pid) do
    with {:ok, %{status: status}} <- state(room_id),
         true <- status != :finished,
         {:ok, game_pid} <- lookup(room_id),
         {:ok, player_supervisor} <- player_supervisor_for(game_pid) do
      opts = [
        room_id: room_id,
        player_id: player_id,
        game_pid: game_pid,
        owner: owner_pid
      ]

      case PlayerSupervisor.start_human(player_supervisor, opts) do
        {:ok, player_pid} -> {:ok, player_pid}
        {:error, {:already_started, player_pid}} -> {:ok, player_pid}
        error -> error
      end
    else
      false -> {:error, :finished}
      error -> error
    end
  end

  @doc "Starts a replacement bot under a room's player supervisor."
  @spec start_bot(term(), term(), term()) :: {:ok, pid()} | {:error, term()}
  def start_bot(room_id, player_id, seed) do
    with {:ok, game_pid} <- lookup(room_id),
         {:ok, player_supervisor} <- player_supervisor_for(game_pid) do
      PlayerSupervisor.start_bot(player_supervisor,
        room_id: room_id,
        player_id: player_id,
        game_pid: game_pid,
        seed: seed
      )
    end
  end

  @doc "Returns the current game state for a room."
  @spec state(term()) :: {:ok, Game.t()} | {:error, :not_found}
  def state(room_id) do
    case lookup(room_id) do
      {:ok, game_pid} -> {:ok, GenServer.call(game_pid, :state)}
      :error -> {:error, :not_found}
    end
  end

  @doc "Returns whether a player is waiting for their first direction."
  @spec waiting_for_input(term(), term()) :: boolean()
  def waiting_for_input(room_id, player_id) do
    case lookup(room_id) do
      {:ok, game_pid} -> MapSet.member?(GenServer.call(game_pid, :waiting_for_input), player_id)
      :error -> false
    end
  end

  @doc "Returns summaries for all currently registered rooms."
  @spec list() :: [%{id: term(), state: Game.t()}]
  def list do
    Registry.entries()
    |> Enum.flat_map(fn {room_id, _pid} ->
      case state(room_id) do
        {:ok, game} -> [%{id: room_id, state: game}]
        {:error, :not_found} -> []
      end
    end)
  end

  @doc "Returns only rooms that players may join."
  @spec joinable() :: [%{id: term(), state: Game.t()}]
  def joinable do
    Enum.filter(list(), fn %{state: game} -> game.status in [:waiting, :running] end)
  end

  @doc "Stops a room by its ID."
  @spec stop(term()) :: :ok | {:error, term()}
  def stop(room_id) do
    case lookup(room_id) do
      {:ok, game_pid} ->
        GenServer.call(game_pid, :stop)

      :error ->
        {:error, :not_found}
    end
  end

  defp generated_room_id do
    "room-" <> Integer.to_string(:erlang.unique_integer([:positive]), 36)
  end

  defp player_supervisor_for(game_pid) do
    GameSupervisor
    |> DynamicSupervisor.which_children()
    |> Enum.find_value({:error, :not_found}, fn {_id, room_pid, :supervisor, _modules} ->
      case Supervisor.which_children(room_pid) do
        [{GameServer, ^game_pid, :worker, _}, {PlayerSupervisor, player_pid, :supervisor, _}] ->
          {:ok, player_pid}

        children ->
          if Enum.any?(children, fn {id, pid, _type, _modules} ->
               id == GameServer and pid == game_pid
             end) do
            case Enum.find(children, fn {id, _pid, _type, _modules} -> id == PlayerSupervisor end) do
              {PlayerSupervisor, player_pid, :supervisor, _} -> {:ok, player_pid}
              _ -> nil
            end
          end
      end
    end)
  end
end
