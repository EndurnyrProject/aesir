defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force01ex do
  @moduledoc """
  Obstacle monsters of the first room of the level 50 solo course.

  ## Behavior

  - Each call spawns 10 Drops, 4 Hydra and 10 Poisonous Toad.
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
    spawn: [%{name: "force_01ex", scope: :shared, unique_name: "force_01ex#50"}]

  @map "force_1-1"
  @on_mob_dead "force_01ex#50::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob1", ctx) do
    ctx
    |> summon(1572, "Drops", [
      {25, 26},
      {15, 25},
      {30, 25},
      {25, 31},
      {24, 19},
      {25, 28},
      {18, 23},
      {24, 25},
      {23, 18},
      {20, 18}
    ])
    |> summon(1579, "Hydra", [{35, 31}, {35, 28}, {35, 25}, {35, 21}])
    |> summon(1556, "Poisonous Toad", [
      {26, 16},
      {26, 15},
      {26, 14},
      {23, 17},
      {23, 18},
      {23, 19},
      {29, 20},
      {23, 16},
      {19, 16},
      {32, 19}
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
