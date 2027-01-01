defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force03ex do
  @moduledoc """
  Obstacle monsters of the third room of the level 50 solo course.

  ## Behavior

  - Each call spawns 3 Hydra and 5 Marse.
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
    spawn: [%{name: "force_03ex", scope: :shared, unique_name: "force_03ex#50"}]

  @map "force_1-1"
  @on_mob_dead "force_03ex#50::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_03", ctx) do
    ctx
    |> summon(1579, "Hydra", [{26, 173}, {21, 173}, {31, 173}])
    |> summon(1551, "Marse", [{26, 186}, {26, 161}, {13, 173}, {38, 173}, {29, 174}])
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
