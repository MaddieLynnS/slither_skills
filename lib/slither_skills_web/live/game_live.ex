defmodule SlitherSkillsWeb.GameLive do
  use SlitherSkillsWeb, :live_view

  alias SlitherSkills.SnakeArena.Game
  alias SlitherSkills.SnakeArena.HumanPlayer
  alias SlitherSkills.SnakeArena.Registry
  alias SlitherSkills.SnakeArena.Rooms
  alias SlitherSkills.SnakeArena.Snake
  alias SlitherSkillsWeb.GameBoard

  @impl true
  def mount(%{"id" => room_id} = params, _session, socket) do
    player_id = Map.get(params, "player_id")

    socket =
      assign(socket,
        page_title: "Game #{room_id}",
        room_id: room_id,
        player_id: player_id,
        player_pid: nil,
        player_joined: false,
        player_dead: false,
        awaiting_input: false
      )

    case Rooms.state(room_id) do
      {:ok, game} ->
        socket = assign_game(socket, game)

        if connected?(socket) do
          subscribe(room_id)
          {:ok, join_human(socket)}
        else
          {:ok, socket}
        end

      {:error, :not_found} ->
        {:ok, assign(socket, game: nil, cells: [], room_missing: true)}
    end
  end

  @impl true
  def handle_info({:game_updated, game}, socket) do
    {:noreply, assign_game(socket, game)}
  end

  @impl true
  def handle_info({:player_waiting, player_id}, socket) do
    if socket.assigns.player_id == player_id do
      {:noreply, assign(socket, :awaiting_input, true)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:player_ready, player_id}, socket) do
    if socket.assigns.player_id == player_id do
      {:noreply, assign(socket, :awaiting_input, false)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("direction", %{"direction" => direction}, socket) do
    if socket.assigns.player_pid && parse_direction(direction) do
      HumanPlayer.direction(socket.assigns.player_pid, parse_direction(direction))
    end

    {:noreply, socket}
  end

  defp subscribe(room_id) do
    Phoenix.PubSub.subscribe(SlitherSkills.PubSub, Registry.topic(room_id))
  end

  defp assign_game(socket, %Game{} = game) do
    player_id = socket.assigns[:player_id]
    joined = socket.assigns[:player_joined] || false
    player_dead = joined and not match?(%Snake{status: :alive}, Map.get(game.snakes, player_id))

    assign(socket,
      game: game,
      room_missing: false,
      player_dead: player_dead
    )
  end

  defp join_human(socket) do
    case socket.assigns.player_id do
      nil ->
        socket

      player_id ->
        case Rooms.join_human(socket.assigns.room_id, player_id, self()) do
          {:ok, player_pid} ->
            assign(socket,
              player_pid: player_pid,
              player_joined: true,
              awaiting_input: Rooms.waiting_for_input(socket.assigns.room_id, player_id)
            )

          {:error, reason} ->
            put_flash(socket, :error, "Unable to join this game: #{inspect(reason)}")
        end
    end
  end

  defp parse_direction("up"), do: :up
  defp parse_direction("down"), do: :down
  defp parse_direction("left"), do: :left
  defp parse_direction("right"), do: :right
  defp parse_direction(_direction), do: nil

  defp status_label(:running), do: "Running"
  defp status_label(:waiting), do: "Waiting"
  defp status_label(:finished), do: "Finished"
  defp status_label(status), do: status |> to_string() |> String.capitalize()

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div :if={@room_missing} class="space-y-6 text-center">
        <div>
          <p class="text-sm font-semibold uppercase tracking-[0.25em] text-primary">Snake Arena</p>
          <h1 class="mt-2 text-3xl font-black">Game not found</h1>
          <p class="mt-3 text-base-content/70">This room may have finished its retention period.</p>
        </div>
        <a class="btn btn-primary" href={~p"/"}>Back to Lobby</a>
      </div>

      <div :if={not @room_missing} class="-mt-6 space-y-4">
        <div class="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <a class="link link-primary text-sm" href={~p"/"}>← Back to Lobby</a>
            <h1 class="mt-2 font-mono text-2xl font-black">Game{@room_id}</h1>
          </div>
          <div class="text-sm text-base-content/60">
            {@game.width} × {@game.height} arena · {map_size(@game.snakes)} snakes · {map_size(
              @game.fruits
            )} fruits
          </div>
          <p class="mt-1 text-base-content/70">
            Tick {@game.tick} · <span class="font-semibold">{status_label(@game.status)}</span>
          </p>
        </div>

        <div
          :if={@player_dead}
          class="alert alert-warning flex-col items-start gap-3 sm:flex-row sm:items-center"
        >
          <div>
            <h2 class="font-bold">Your snake was eliminated.</h2>
            <p class="text-sm">Return to the lobby to choose another game.</p>
          </div>
          <div class="flex gap-2 sm:ml-auto">
            <a class="btn btn-ghost btn-sm" href={~p"/"}>Back to Lobby</a>
          </div>
        </div>

        <GameBoard.board
          game={@game}
          player_id={@player_id}
          awaiting_input={@awaiting_input}
          interactive
        />

        <div class="flex flex-wrap gap-4 text-sm text-base-content/70">
          <span><span class="mr-2 inline-block h-3 w-3 rounded-sm bg-blue-500 align-middle"></span>Snake body</span>
          <span><span class="mr-2 inline-block h-3 w-3 rounded-sm bg-blue-500 align-middle ring-2 ring-base-content"></span>Snake head</span>
          <span><span class="mr-2 inline-block h-3 w-3 rounded-sm bg-blue-500 align-middle ring-2 ring-primary"></span>Your snake</span>
          <span><span class="mr-2 inline-block h-3 w-3 rounded-full bg-blue-400 align-middle"></span>Fruit</span>
        </div>

        <div :if={@game.status == :finished} class="alert alert-info">
          This game has finished. The room will remain visible briefly before it closes.
        </div>
      </div>
    </Layouts.app>
    """
  end
end
