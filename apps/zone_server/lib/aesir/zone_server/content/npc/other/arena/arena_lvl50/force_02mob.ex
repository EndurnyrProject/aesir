defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force02mob do
  @moduledoc """
  Monsters of the second room of the level 50 solo course.

  ## Behavior

  - Spawns 3 Familiar, 3 Ghoul and 5 Mummy when the room starts.
  - Killing them is optional: the player only has to reach the exit.
  - A course reset removes the ones still alive.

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
    spawn: [%{name: "force_02mob", scope: :shared, unique_name: "force_02mob#50"}]

  @map "force_1-1"
  @on_mob_dead "force_02mob#50::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob2", ctx) do
    ctx
    |> summon(1419, "Familiar", [{24, 76}, {28, 76}, {24, 86}])
    |> summon(1423, "Ghoul", [{26, 86}, {25, 100}, {26, 118}])
    |> summon(1393, "Mummy", [{28, 79}, {23, 87}, {28, 99}, {23, 112}, {28, 128}])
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
