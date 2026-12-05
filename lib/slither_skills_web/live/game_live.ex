defmodule SlitherSkillsWeb.GameLive do
  use SlitherSkillsWeb, :live_view

  alias SlitherSkills.SnakeArena.Game
  alias SlitherSkills.SnakeArena.HumanPlayer
  alias SlitherSkills.SnakeArena.Registry
  alias SlitherSkills.SnakeArena.Rooms
  alias SlitherSkills.SnakeArena.Snake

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
        player_dead: false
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
  def handle_event("direction", %{"direction" => direction}, socket) do
    if socket.assigns.player_pid && parse_direction(direction) do
      HumanPlayer.direction(socket.assigns.player_pid, parse_direction(direction))
    end

    {:noreply, socket}
  end

  @impl true
  def handle_event("rejoin", _params, socket) do
    case socket.assigns.player_pid && HumanPlayer.rejoin(socket.assigns.player_pid) do
      :ok ->
        {:ok, game} = Rooms.state(socket.assigns.room_id)
        {:noreply, assign_game(assign(socket, player_dead: false), game)}

      _ ->
        {:noreply, put_flash(socket, :error, "Unable to rejoin this game.")}
    end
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
      cells: board_cells(game, player_id),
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
            assign(socket, player_pid: player_pid, player_joined: true)

          {:error, reason} ->
            put_flash(socket, :error, "Unable to join this game: #{inspect(reason)}")
        end
    end
  end

  defp board_cells(game, player_id) do
    cells =
      for y <- 0..(game.height - 1), x <- 0..(game.width - 1), into: %{} do
        {{x, y}, :empty}
      end

    cells =
      Enum.reduce(game.fruits, cells, fn {_id, fruit}, cells ->
        Map.put(cells, fruit.position, {:fruit, fruit.color})
      end)

    Enum.reduce(game.snakes, cells, fn {id, snake}, cells ->
      Enum.with_index(snake.body)
      |> Enum.reduce(cells, fn {position, index}, cells ->
        kind = if index == 0, do: :head, else: :body
        Map.put(cells, position, {:snake, kind, snake.color, id == player_id})
      end)
    end)
    |> Enum.sort_by(fn {{x, y}, _kind} -> {y, x} end)
  end

  defp cell_class(:empty),
    do: "h-5 w-5 border border-base-300/40 bg-base-100 sm:h-6 sm:w-6 lg:h-7 lg:w-7"

  defp cell_class({:fruit, color}),
    do: "h-5 w-5 rounded-full sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{fruit_color(color)}"

  defp cell_class({:snake, :head, color}),
    do:
      "h-5 w-5 rounded-sm ring-2 ring-base-content sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{snake_color(color)}"

  defp cell_class({:snake, :body, color}),
    do: "h-5 w-5 rounded-sm sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{snake_color(color)}"

  defp cell_class({:snake, :head, color, true}),
    do: "h-5 w-5 rounded-sm ring-4 ring-primary sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{snake_color(color)}"

  defp cell_class({:snake, :head, color, false}), do: cell_class({:snake, :head, color})

  defp cell_class({:snake, :body, color, true}),
    do: "h-5 w-5 rounded-sm ring-2 ring-primary sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{snake_color(color)}"

  defp cell_class({:snake, :body, color, false}), do: cell_class({:snake, :body, color})

  defp parse_direction("up"), do: :up
  defp parse_direction("down"), do: :down
  defp parse_direction("left"), do: :left
  defp parse_direction("right"), do: :right
  defp parse_direction(_direction), do: nil

  defp snake_color(:pink), do: "bg-pink-500"
  defp snake_color(:red), do: "bg-red-500"
  defp snake_color(:blue), do: "bg-blue-500"
  defp snake_color(:green), do: "bg-green-500"
  defp snake_color(:yellow), do: "bg-yellow-400"
  defp snake_color(:purple), do: "bg-purple-500"
  defp snake_color(:orange), do: "bg-orange-500"

  defp fruit_color(:pink), do: "bg-pink-400"
  defp fruit_color(:red), do: "bg-red-400"
  defp fruit_color(:blue), do: "bg-blue-400"
  defp fruit_color(:green), do: "bg-green-400"
  defp fruit_color(:yellow), do: "bg-yellow-300"
  defp fruit_color(:purple), do: "bg-purple-400"
  defp fruit_color(:orange), do: "bg-orange-400"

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

      <div :if={not @room_missing} class="-mt-8 space-y-4">
        <div class="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
          <div>
            <a class="link link-primary text-sm" href={~p"/"}>← Back to Lobby</a>
            <h1 class="mt-2 font-mono text-2xl font-black">Game{@room_id}</h1>
            <p class="mt-1 text-base-content/70">
              Tick {@game.tick} · <span class="font-semibold">{status_label(@game.status)}</span>
            </p>
          </div>
          <div class="text-sm text-base-content/60">
            {@game.width} × {@game.height} arena · {map_size(@game.snakes)} snakes · {map_size(
              @game.fruits
            )} fruits
          </div>
        </div>

        <div
          :if={@player_dead}
          class="alert alert-warning flex-col items-start gap-3 sm:flex-row sm:items-center"
        >
          <div>
            <h2 class="font-bold">Your snake was eliminated.</h2>
            <p class="text-sm">You can rejoin this game with a new snake or return to the lobby.</p>
          </div>
          <div class="flex gap-2 sm:ml-auto">
            <button class="btn btn-warning btn-sm" phx-click="rejoin">Rejoin Game</button>
            <a class="btn btn-ghost btn-sm" href={~p"/"}>Back to Lobby</a>
          </div>
        </div>

        <div
          id="game-board"
          class="overflow-auto rounded-box border border-base-300 bg-base-300 p-3 shadow-lg outline-none focus:ring-2 focus:ring-primary sm:p-5"
          tabindex="0"
          phx-hook="GameBoard"
        >
          <div
            class="mx-auto grid w-fit gap-px"
            style={"grid-template-columns: repeat(#{@game.width}, minmax(0, 1fr));"}
            aria-label="Snake game board"
          >
            <div :for={{_position, kind} <- @cells} class={cell_class(kind)}></div>
          </div>
        </div>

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
