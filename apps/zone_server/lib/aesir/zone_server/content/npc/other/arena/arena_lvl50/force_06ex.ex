defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force06ex do
  @moduledoc """
  Obstacle monsters of the sixth room of the level 50 solo course.

  ## Behavior

  - Each call spawns 3 Smokie, 2 Golem, 2 Skel Worker, 2 Scorpion and 2 Sandman.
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
    spawn: [%{name: "force_06ex", scope: :shared, unique_name: "force_06ex#50"}]

  @map "force_1-1"
  @on_mob_dead "force_06ex#50::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_06", ctx) do
    ctx
    |> summon(1561, "Smokie", [{173, 118}, {173, 108}, {173, 99}])
    |> summon(1540, "Golem", [{171, 108}])
    |> summon(1469, "Skel Worker", [{171, 99}, {171, 85}])
    |> summon(1540, "Golem", [{171, 90}])
    |> summon(1559, "Scorpion", [{171, 79}, {175, 118}])
    |> summon(1558, "Sandman", [{175, 108}, {175, 99}])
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
