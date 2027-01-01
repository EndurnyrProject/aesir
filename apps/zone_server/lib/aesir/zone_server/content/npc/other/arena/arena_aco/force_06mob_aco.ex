defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force06mobAco do
  @moduledoc """
  Obstacle monsters of the sixth room of the Acolyte course.

  ## Behavior

  - Spawns 17 Hydra along the corridor when the room starts.
  - Killing them is optional: the player only has to reach the exit.
  - A course reset removes the ones still alive.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_06mob", scope: :shared, unique_name: "force_06mob#aco"}]

  @map "force_5-1"
  @on_mob_dead "force_06mob#aco::OnMyMobDead"
  @hydra_cells [
    {170, 124},
    {170, 121},
    {173, 116},
    {175, 113},
    {175, 110},
    {170, 106},
    {173, 106},
    {176, 106},
    {179, 106},
    {174, 100},
    {174, 96},
    {174, 92},
    {174, 88},
    {170, 80},
    {173, 80},
    {176, 80},
    {179, 80}
  ]

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::On06_Start")
    |> summon(1579, "Hydra", @hydra_cells)
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  defp summon(ctx, mob_id, name, cells) do
    Enum.reduce(cells, ctx, fn {x, y}, ctx ->
      summon_mob(ctx, mob_id: mob_id, map: @map, at: {x, y}, name: name, event: @on_mob_dead)
    end)
  end
end
