defmodule SlitherSkillsWeb.GameBoard do
  @moduledoc "Reusable Snake Arena board renderer."

  use SlitherSkillsWeb, :html

  attr :game, :map, required: true
  attr :player_id, :any, default: nil
  attr :compact, :boolean, default: false
  attr :awaiting_input, :boolean, default: false
  attr :interactive, :boolean, default: false

  def board(assigns) do
    assigns = assign(assigns, :cells, board_cells(assigns.game, assigns.player_id))

    ~H"""
    <div
      id={if @interactive, do: "game-board", else: nil}
      class={[
        "relative overflow-auto rounded-box border border-base-300 bg-base-300 shadow-lg",
        if(@compact, do: "p-2", else: "p-3 sm:p-5"),
        if(@interactive, do: "outline-none focus:ring-2 focus:ring-primary")
      ]}
      tabindex={if @interactive, do: "0", else: nil}
      phx-hook={if @interactive, do: "GameBoard", else: nil}
    >
      <div
        :if={@awaiting_input}
        class="pointer-events-none absolute inset-0 z-10 flex items-center justify-center bg-base-100/75 p-6 text-center backdrop-blur-[1px]"
      >
        <span class="rounded-box bg-base-100/90 px-5 py-3 text-lg font-bold shadow-md sm:text-xl">
          Hit any arrow key to start game
        </span>
      </div>

      <div
        class="mx-auto grid w-fit gap-px"
        style={"grid-template-columns: repeat(#{@game.width}, minmax(0, 1fr));"}
        aria-label="Snake game board"
      >
        <div :for={{_position, kind} <- @cells} class={cell_class(kind, @compact)}>
          <span
            :if={@awaiting_input and active_head?(kind)}
            class="absolute left-1/2 top-full z-30 flex -translate-x-1/2 flex-col items-center text-sm font-black text-base-content drop-shadow-sm"
          >
            <span class="text-xl leading-4">↑</span>
            <span>You</span>
          </span>
        </div>
      </div>
    </div>
    """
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

  defp active_head?({:snake, :head, _color, true}), do: true
  defp active_head?(_kind), do: false

  defp cell_class(:empty, true), do: "h-1 w-1 border border-base-300/40 bg-base-100"

  defp cell_class(:empty, false),
    do: "h-5 w-5 border border-base-300/40 bg-base-100 sm:h-6 sm:w-6 lg:h-7 lg:w-7"

  defp cell_class({:fruit, color}, true), do: "h-1 w-1 rounded-full #{fruit_color(color)}"

  defp cell_class({:fruit, color}, false),
    do: "h-5 w-5 rounded-full sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{fruit_color(color)}"

  defp cell_class({:snake, :head, color}, true),
    do: "h-1 w-1 rounded-sm ring-1 ring-base-content #{snake_color(color)}"

  defp cell_class({:snake, :head, color}, false),
    do:
      "h-5 w-5 rounded-sm ring-2 ring-base-content sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{snake_color(color)}"

  defp cell_class({:snake, :body, color}, true),
    do: "h-1 w-1 rounded-sm #{snake_color(color)}"

  defp cell_class({:snake, :body, color}, false),
    do: "h-5 w-5 rounded-sm sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{snake_color(color)}"

  defp cell_class({:snake, :head, _color, true}, true),
    do: "relative h-1 w-1 rounded-sm bg-black ring-2 ring-primary dark:bg-white"

  defp cell_class({:snake, :head, _color, true}, false),
    do:
      "relative h-5 w-5 rounded-sm bg-black ring-4 ring-primary dark:bg-white sm:h-6 sm:w-6 lg:h-7 lg:w-7"

  defp cell_class({:snake, :head, color, false}, compact),
    do: cell_class({:snake, :head, color}, compact)

  defp cell_class({:snake, :body, color, true}, true),
    do: "h-1 w-1 rounded-sm ring-1 ring-primary #{snake_color(color)}"

  defp cell_class({:snake, :body, color, true}, false),
    do: "h-5 w-5 rounded-sm ring-2 ring-primary sm:h-6 sm:w-6 lg:h-7 lg:w-7 #{snake_color(color)}"

  defp cell_class({:snake, :body, color, false}, compact),
    do: cell_class({:snake, :body, color}, compact)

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
end
