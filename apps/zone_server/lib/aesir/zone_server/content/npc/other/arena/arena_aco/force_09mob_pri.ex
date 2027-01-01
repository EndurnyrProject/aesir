defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force09mobPri do
  @moduledoc """
  Monsters to defeat in the final room of the Priest course.

  ## Behavior

  - Below base level 70, spawns a Zombie Prisoner, a Skeleton Prisoner and 4 Zombie.
  - Otherwise spawns a single boss: a Mimic below level 80, a Wraith Dead below level 90, or a
    Dark Illusion from level 90 on.
  - The Skeleton Prisoner is shown as "Skel Prisoner" and the Wraith Dead as "Wrath Dead".
  - When all of them are dead, the guide announces the victory, the finish time is recorded and
    the exit opens.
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
    spawn: [%{name: "force_09mob", scope: :shared, unique_name: "force_09mob#pri"}]

  @map "force_5-1"
  @on_mob_dead "force_09mob#pri::OnMyMobDead"

  @impl true
  def on_event("OnOn1", ctx), do: summon_one(ctx, 1474, "Mimic")
  def on_event("OnOn2", ctx), do: summon_one(ctx, 1566, "Wrath Dead")
  def on_event("OnOn3", ctx), do: summon_one(ctx, 1605, "Dark Illusion")

  def on_event("OnOn4", ctx) do
    ctx
    |> summon_one(1480, "Zombie Prisoner")
    |> summon_one(1479, "Skel Prisoner")
    |> summon_mob_area(
      mob_id: 1394,
      map: @map,
      area: {88, 89, 111, 110},
      amount: 4,
      name: "Zombie",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx
      |> donpcevent("Trocco#aco2::On09_End")
      |> set_server_temp_var("arn_2", gettimetick(ctx, 2))
      |> donpcevent("arena_aco2::OnReset_09")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnOn1", ctx)

  defp summon_one(ctx, mob_id, name) do
    summon_mob(ctx,
      mob_id: mob_id,
      map: @map,
      at: {Enum.random(88..111), Enum.random(89..110)},
      name: name,
      event: @on_mob_dead
    )
  end
end
