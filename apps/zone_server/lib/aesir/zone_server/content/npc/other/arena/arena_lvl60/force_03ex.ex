defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force03ex do
  @moduledoc """
  Obstacle monsters of the third room of the level 60 solo course.

  ## Behavior

  - Each call spawns 6 Hydra and 4 Obeaune.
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
    spawn: [%{name: "force_03ex", scope: :shared, unique_name: "force_03ex#60"}]

  @map "force_2-1"
  @on_mob_dead "force_03ex#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    ctx
    |> summon(1579, "Hydra", [{26, 173}, {21, 173}, {31, 173}, {26, 178}, {21, 178}, {31, 178}])
    |> summon(1425, "Obeaune", [{19, 174}, {26, 161}, {13, 173}, {38, 173}])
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
