defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force04ex do
  @moduledoc """
  Obstacle monsters of the fourth room of the level 60 solo course.

  ## Behavior

  - Each call spawns 2 Sasquatch, 2 Baby Leopard, a Chepet and 2 Dokebi.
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
    spawn: [%{name: "force_04ex", scope: :shared, unique_name: "force_04ex#60"}]

  @map "force_2-1"
  @on_mob_dead "force_04ex#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    ctx
    |> summon(1442, "Sasquatch", [{84, 177}, {125, 170}])
    |> summon(1524, "Baby Leopard", [{109, 172}, {121, 172}])
    |> summon(1444, "Chepet", [{104, 173}])
    |> summon(1491, "Dokebi", [{75, 174}, {102, 176}])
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
