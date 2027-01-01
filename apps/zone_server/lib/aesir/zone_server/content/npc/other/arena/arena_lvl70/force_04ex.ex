defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force04ex do
  @moduledoc """
  Obstacle monsters of the fourth room of the level 70 solo course.

  ## Behavior

  - Each call spawns 6 Bathory.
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
    spawn: [%{name: "force_04ex", scope: :shared, unique_name: "force_04ex#70"}]

  @map "force_3-1"
  @on_mob_dead "force_04ex#70::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_04", ctx) do
    summon(ctx, 1525, "Bathory", [
      {94, 179},
      {110, 179},
      {90, 170},
      {100, 170},
      {125, 178},
      {125, 169}
    ])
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
