defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force02ex do
  @moduledoc """
  Obstacle monsters of the second room of the level 70 solo course.

  ## Behavior

  - Each call spawns 3 Archer Skeleton, 4 Mummy and 5 Ghoul.
  - Killing them does not count towards the room; they are removed when it is cleared or the
    course resets.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl70.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_02ex", scope: :shared, unique_name: "force_02ex#70"}]

  @map "force_3-1"
  @on_mob_dead "force_02ex#70::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob2", ctx) do
    ctx
    |> summon(1420, "Archer Skeleton", [{21, 78}, {22, 93}, {29, 93}])
    |> summon(1393, "Mummy", [{25, 101}, {26, 101}, {27, 101}, {28, 101}])
    |> summon(1423, "Ghoul", [{24, 104}, {24, 113}, {29, 120}, {29, 126}, {30, 110}])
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
