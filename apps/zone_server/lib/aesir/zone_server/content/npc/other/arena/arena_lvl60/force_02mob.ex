defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force02mob do
  @moduledoc """
  Monsters of the second room of the level 60 solo course.

  ## Behavior

  - Spawns 8 Drainliar, 3 Requiem, 5 Ghoul, 4 Zerom, 5 Matyr and 5 Orc Zombie when the room
    starts.
  - Killing them is optional: the player only has to reach the exit.
  - A course reset removes the ones still alive.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_02mob", scope: :shared, unique_name: "force_02mob#60"}]

  @map "force_2-1"
  @on_mob_dead "force_02mob#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    ctx
    |> summon(1434, "Drainliar", [
      {24, 76},
      {28, 76},
      {24, 86},
      {24, 76},
      {28, 76},
      {24, 86},
      {24, 76},
      {28, 76}
    ])
    |> summon(1468, "Requiem", [{23, 76}, {27, 76}, {25, 86}])
    |> summon(1423, "Ghoul", [{26, 86}, {25, 100}, {26, 118}, {25, 100}, {26, 118}])
    |> summon(1470, "Zerom", [{28, 79}, {23, 87}, {28, 99}, {23, 112}])
    |> summon(1460, "Matyr", List.duplicate({28, 128}, 3))
    |> summon(1463, "Orc Zombie", List.duplicate({28, 128}, 5))
    |> summon(1460, "Matyr", List.duplicate({28, 128}, 2))
  end

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnReset", ctx)

  defp summon(ctx, mob_id, name, cells) do
    Enum.reduce(cells, ctx, fn {x, y}, ctx ->
      summon_mob(ctx, mob_id: mob_id, map: @map, at: {x, y}, name: name, event: @on_mob_dead)
    end)
  end
end
