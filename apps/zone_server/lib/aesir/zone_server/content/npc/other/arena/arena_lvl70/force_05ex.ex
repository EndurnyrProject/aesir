defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force05ex do
  @moduledoc """
  Obstacle monsters of the fifth room of the level 70 solo course.

  ## Behavior

  - Each call spawns either a Ride Word or a Mantis.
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
    spawn: [%{name: "force_05ex", scope: :shared, unique_name: "force_05ex#70"}]

  @map "force_3-1"
  @on_mob_dead "force_05ex#70::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_05", ctx) do
    {mob_id, name, at} =
      Enum.random([{1478, "Ride Word", {174, 174}}, {1457, "Mantis", {173, 173}}])

    summon_mob(ctx, mob_id: mob_id, map: @map, at: at, name: name, event: @on_mob_dead)
  end

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnReset", ctx)
end
