defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force04ex do
  @moduledoc """
  Obstacle monsters of the fourth room of the level 50 solo course.

  ## Behavior

  - Each call spawns 9 Familiar and 5 Flora.
  - Killing them does not count towards the room; they are removed when it is cleared or the
    course resets.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl50.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_04ex", scope: :shared, unique_name: "force_04ex#50"}]

  @map "force_1-1"
  @on_mob_dead "force_04ex#50::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_04", ctx) do
    ctx
    |> summon(1419, "Familiar", [
      {99, 174},
      {103, 174},
      {107, 174},
      {111, 176},
      {115, 176},
      {119, 172},
      {95, 178},
      {100, 178},
      {105, 172}
    ])
    |> summon(1575, "Flora", [{110, 172}, {115, 172}, {120, 172}, {125, 172}, {105, 178}])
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
