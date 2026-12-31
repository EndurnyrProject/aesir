defmodule Aesir.ZoneServer.Gm.Commands.Monster do
  @moduledoc "Spawns one-shot monsters around the issuer's original position."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Gm.MonsterRequest
  alias Aesir.ZoneServer.Gm.Operation
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Coordinator

  @impl true
  def name, do: "monster"

  @impl true
  def execute(args, %{game_state: %{map_name: map, x: x, y: y}} = ctx) do
    text = Map.get_lazy(ctx, :raw_args, fn -> Enum.join(args, " ") end)

    case MonsterRequest.parse(text, Config.atcommand_spawn_quantity_limit()) do
      {:ok, request} -> Operation.start(ctx, name(), fn -> spawn_near(map, {x, y}, request) end)
      {:error, :usage} -> {:error, "Usage: @monster <monster> [count] [name]"}
      {:error, :emperium} -> {:error, "Emperium cannot be spawned."}
      {:error, :unknown} -> {:error, "Invalid monster ID or name."}
    end
  end

  defp spawn_near(map, center, {id, display, count, radius}) do
    successes =
      Enum.count(1..count, fn _ ->
        {x, y} = Cell.random_traversable_near(map, center, radius)
        match?({:ok, _}, Coordinator.summon_mob(map, id, x, y, name: display))
      end)

    {if(successes > 0, do: :ok, else: :error), "Spawned #{successes}/#{count}."}
  end
end
