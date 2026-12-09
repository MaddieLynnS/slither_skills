defmodule SlitherSkillsWeb.PlayerLobbyLive do
  use SlitherSkillsWeb, :live_view

  alias SlitherSkills.SnakeArena.Rooms

  @refresh_interval 2_000

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Slither Skills Lobby")
      |> assign(:rooms, Rooms.joinable())
      |> assign(:player_id, new_player_id())

    if connected?(socket), do: schedule_refresh()

    {:ok, socket}
  end

  @impl true
  def handle_info(:refresh, socket) do
    schedule_refresh()
    {:noreply, assign(socket, :rooms, Rooms.joinable())}
  end

  @impl true
  def handle_event("create_room", _params, socket) do
    player_id = socket.assigns.player_id

    case Rooms.create(wait_for_human: true, starter_player_id: player_id) do
      {:ok, room_id, _room_supervisor} ->
        {:noreply, push_navigate(socket, to: room_path(room_id, player_id))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Unable to create game: #{inspect(reason)}")}
    end
  end

  defp schedule_refresh, do: Process.send_after(self(), :refresh, @refresh_interval)

  defp room_path(room_id, player_id),
    do:
      "/game/" <>
        URI.encode(room_id_string(room_id)) <> "?player_id=" <> URI.encode_www_form(player_id)

  defp room_id_string(room_id) when is_binary(room_id), do: room_id
  defp room_id_string(room_id), do: inspect(room_id)

  defp new_player_id do
    "human-" <> Integer.to_string(:erlang.unique_integer([:positive]), 36)
  end

  defp alive_count(game) do
    Enum.count(game.snakes, fn {_id, snake} -> snake.status == :alive end)
  end

  defp status_label(:running), do: "Running"
  defp status_label(:waiting), do: "Waiting"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="space-y-8">
        <div class="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <h1 class="mt-2 text-4xl font-black tracking-tight">Slither Skills Arena</h1>
            <p class="text-sm font-semibold uppercase tracking-[0.25em] text-primary">Player Lobby</p>
            <p class="mt-3 max-w-2xl text-base-content/70">
              Choose an available game to watch or join.
            </p>
          </div>
          <button class="btn btn-primary" phx-click="create_room">Create Game</button>
        </div>

        <div
          :if={@rooms == []}
          class="rounded-box border border-base-300 bg-base-200 p-10 text-center"
        >
          <h2 class="text-xl font-bold">No joinable games</h2>
          <p class="mt-2 text-base-content/70">Create a game or check back soon.</p>
        </div>

        <div :if={@rooms != []} class="grid gap-4 md:grid-cols-2">
          <article :for={room <- @rooms} class="card border border-base-300 bg-base-200 shadow-sm">
            <div class="card-body gap-4">
              <div class="flex items-start justify-between gap-4">
                <div>
                  <h2 class="card-title font-mono text-base">{room_id_string(room.id)}</h2>
                  <p class="text-sm text-base-content/60">Tick {room.state.tick}</p>
                </div>
                <span class="badge badge-success">{status_label(room.state.status)}</span>
              </div>

              <div class="grid grid-cols-2 gap-3 text-sm">
                <div class="rounded-box bg-base-100 p-3">
                  <p class="text-base-content/60">Players</p>
                  <p class="mt-1 text-2xl font-bold">{alive_count(room.state)}</p>
                </div>
                <div class="rounded-box bg-base-100 p-3">
                  <p class="text-base-content/60">Arena</p>
                  <p class="mt-1 text-2xl font-bold">{room.state.width} × {room.state.height}</p>
                </div>
              </div>

              <div class="card-actions justify-end">
                <a class="btn btn-primary" href={room_path(room.id, @player_id)}>Join Game</a>
              </div>
            </div>
          </article>
        </div>

        <p class="text-center text-sm text-base-content/50">
          Available games refresh every two seconds.
        </p>
      </div>
    </Layouts.app>
    """
  end
end
