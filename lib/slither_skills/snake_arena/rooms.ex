defmodule SlitherSkills.SnakeArena.Rooms do
  @moduledoc "Public room lifecycle operations."

  alias SlitherSkills.SnakeArena.GameSupervisor
  alias SlitherSkills.SnakeArena.Game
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

  @doc "Returns the current game state for a room."
  @spec state(term()) :: {:ok, Game.t()} | {:error, :not_found}
  def state(room_id) do
    case lookup(room_id) do
      {:ok, game_pid} -> {:ok, GenServer.call(game_pid, :state)}
      :error -> {:error, :not_found}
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
end
