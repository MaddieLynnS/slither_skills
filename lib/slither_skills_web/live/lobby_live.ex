defmodule SlitherSkillsWeb.LobbyLive do
  use SlitherSkillsWeb, :live_view

  alias SlitherSkills.SnakeArena.Rooms
  alias SlitherSkillsWeb.GameBoard

  @refresh_interval 2_000

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Admin Lobby")
      |> assign(:rooms, Rooms.list())

    if connected?(socket), do: schedule_refresh()

    {:ok, socket}
  end

  @impl true
  def handle_info(:refresh, socket) do
    schedule_refresh()
    {:noreply, assign(socket, :rooms, Rooms.list())}
  end

  @impl true
  def handle_event("create_room", _params, socket) do
    case Rooms.create() do
      {:ok, room_id, _room_supervisor} ->
        {:noreply,
         socket
         |> assign(:rooms, Rooms.list())
         |> put_flash(:info, "Created game #{room_id}.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Unable to create game: #{inspect(reason)}")}
    end
  end

  @impl true
  def handle_event("stop_room", %{"room-id" => room_id}, socket) do
    case Rooms.stop(room_id) do
      :ok ->
        {:noreply,
         socket
         |> assign(:rooms, Rooms.list())
         |> put_flash(:info, "Game #{room_id} has finished.")}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> assign(:rooms, Rooms.list())
         |> put_flash(:error, "That game is no longer available.")}
    end
  end

  defp schedule_refresh, do: Process.send_after(self(), :refresh, @refresh_interval)

  defp room_path(room_id), do: "/game/" <> URI.encode(room_id_string(room_id))

  defp room_id_string(room_id) when is_binary(room_id), do: room_id
  defp room_id_string(room_id), do: inspect(room_id)

  defp alive_count(game) do
    Enum.count(game.snakes, fn {_id, snake} -> snake.status == :alive end)
  end

  defp status_label(:running), do: "Running"
  defp status_label(:waiting), do: "Waiting"
  defp status_label(:finished), do: "Finished"
  defp status_label(status), do: status |> to_string() |> String.capitalize()

  defp status_class(:running), do: "badge-success"
  defp status_class(:waiting), do: "badge-warning"
  defp status_class(:finished), do: "badge-neutral"
  defp status_class(_status), do: "badge-ghost"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div class="space-y-8">
        <div class="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <h1 class="mt-2 text-4xl font-black tracking-tight">Slither Skills Arena</h1>
            <p class="text-sm font-semibold uppercase tracking-[0.25em] text-primary">Game Lobby</p>
            <p class="mt-3 max-w-2xl text-base-content/70">
              Watch independent bot games, or create a new game to observe.
            </p>
          </div>
          <button
            class="btn btn-primary"
            phx-click="create_room"
          >
            Create Game
          </button>
        </div>

        <div
          :if={@rooms == []}
          class="rounded-box border border-base-300 bg-base-200 p-10 text-center"
        >
          <h2 class="text-xl font-bold">No games yet</h2>
          <p class="mt-2 text-base-content/70">Create a game to start watching the bots.</p>
        </div>

        <div :if={@rooms != []} class="grid gap-4 md:grid-cols-2">
          <article :for={room <- @rooms} class="card border border-base-300 bg-base-200 shadow-sm">
            <div class="card-body gap-4">
              <div class="flex items-start justify-between gap-4">
                <div>
                  <h2 class="card-title font-mono text-base">{room_id_string(room.id)}</h2>
                  <p class="text-sm text-base-content/60">Tick {room.state.tick}</p>
                </div>
                <span class={"badge #{status_class(room.state.status)}"}>{status_label(
                  room.state.status
                )}</span>
              </div>

              <GameBoard.board game={room.state} compact />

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
                <a class="btn btn-outline" href={room_path(room.id)}>Watch Game</a>
                <button
                  :if={room.state.status != :finished}
                  class="btn btn-error btn-outline"
                  phx-click="stop_room"
                  phx-value-room-id={room_id_string(room.id)}
                >
                  Stop Game
                </button>
              </div>
            </div>
          </article>
        </div>

        <p class="text-center text-sm text-base-content/50">Game list refreshes every two seconds.</p>
      </div>
    </Layouts.app>
    """
  end
end
