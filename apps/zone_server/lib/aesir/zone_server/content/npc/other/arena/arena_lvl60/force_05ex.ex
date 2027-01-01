defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force05ex do
  @moduledoc """
  Obstacle monsters of the fifth room of the level 60 solo course.

  ## Behavior

  - Each call spawns 11 Hydra and a Kapha.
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
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_05ex", scope: :shared, unique_name: "force_05ex#60"}]

  @map "force_2-1"
  @on_mob_dead "force_05ex#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_05", ctx) do
    ctx
    |> summon(1579, "Hydra", [
      {168, 177},
      {170, 179},
      {177, 179},
      {179, 178},
      {179, 170},
      {177, 168},
      {170, 168},
      {173, 174},
      {174, 174},
      {173, 173},
      {174, 173}
    ])
    |> summon(1543, "Kapha", [{173, 181}])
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
