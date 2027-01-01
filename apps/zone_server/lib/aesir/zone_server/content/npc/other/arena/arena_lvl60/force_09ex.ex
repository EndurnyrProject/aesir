defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force09ex do
  @moduledoc """
  Obstacle monsters of the boss room of the level 60 solo course.

  ## Behavior

  - Each call spawns 4 Horong and 22 Greatest General.
  - Killing them does not count towards the room; they are removed when it is cleared or the
    course resets.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  - Kept one Greatest General at (196, 102), inside the wall outside the boss room, as in the
    original.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_09ex", scope: :shared, unique_name: "force_09ex#60"}]

  @map "force_2-1"
  @on_mob_dead "force_09ex#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_09", ctx) do
    ctx
    |> summon(1578, "Horong", [{90, 100}, {92, 100}, {99, 100}, {105, 100}])
    |> summon(1541, "Greatest General", [
      {91, 108},
      {91, 104},
      {91, 100},
      {91, 96},
      {91, 92},
      {95, 108},
      {99, 108},
      {100, 108},
      {104, 108},
      {108, 108},
      {108, 104},
      {108, 100},
      {108, 96},
      {108, 92},
      {104, 102},
      {196, 102},
      {114, 100},
      {121, 100},
      {85, 100},
      {78, 100},
      {96, 118},
      {103, 118}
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
