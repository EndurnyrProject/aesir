defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force07ex do
  @moduledoc """
  Obstacle monsters of the seventh room of the level 50 solo course.

  ## Behavior

  - Each call spawns 20 Hydra and 2 Punk.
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
    spawn: [%{name: "force_07ex", scope: :shared, unique_name: "force_07ex#50"}]

  @map "force_1-1"
  @on_mob_dead "force_07ex#50::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_07", ctx) do
    ctx
    |> summon(1579, "Hydra", [
      {163, 36},
      {167, 36},
      {171, 36},
      {175, 36},
      {179, 36},
      {183, 36},
      {183, 32},
      {183, 28},
      {183, 24},
      {183, 20},
      {183, 16},
      {179, 16},
      {175, 16},
      {171, 16},
      {167, 16},
      {163, 16},
      {163, 20},
      {163, 24},
      {163, 28},
      {163, 32}
    ])
    |> summon(1481, "Punk", [{163, 31}, {163, 23}])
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
