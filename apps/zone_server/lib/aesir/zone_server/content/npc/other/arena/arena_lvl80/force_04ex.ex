defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force04ex do
  @moduledoc """
  Obstacle monsters of the fourth room of the level 80 solo course.

  ## Behavior

  - Each call spawns 5 Archer Skeleton, a Pasana, 2 Minorous and a Lava Golem.
  - Killing them does not count towards the room; they are removed when it is cleared or the
    course resets.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl80.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_04ex", scope: :shared, unique_name: "force_04ex#80"}]

  @map "force_4-1"
  @on_mob_dead "force_04ex#80::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_04", ctx) do
    ctx
    |> summon(1420, "Archer Skeleton", [{99, 174}, {101, 174}, {103, 174}, {105, 174}, {107, 174}])
    |> summon(1464, "Pasana", [{109, 177}])
    |> summon(1461, "Minorous", [{99, 170}, {111, 170}])
    |> summon(1549, "Lava Golem", [{110, 170}])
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
