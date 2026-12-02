defmodule SlitherSkills.SnakeArena.PlayerRegistry do
  @moduledoc "Registry for players scoped by room ID and player ID."

  @name __MODULE__

  @doc "Looks up a player within a room."
  @spec lookup(term(), term()) :: {:ok, pid()} | :error
  def lookup(room_id, player_id) do
    case Elixir.Registry.lookup(@name, {room_id, player_id}) do
      [{pid, _value}] -> {:ok, pid}
      [] -> :error
    end
  end

  @doc "Returns the registry name used by the application supervision tree."
  @spec name() :: module()
  def name, do: @name
end
