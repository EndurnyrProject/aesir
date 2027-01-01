defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force08mob do
  @moduledoc """
  Monster wave of the eighth room in the Izlude party arena.

  ## Behavior

  - Places a Khalitzburg, a Ghostring and a Chimera at fixed spots when a party enters.
  - Scatters 32 more monsters, each on its own random cell of the room.
  - Removes the surviving monsters without clearing the room when the arena resets.
  - Once every monster is dead, opens the way to the ninth room, announces it and advances
    the arena's progress counter.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Inkfish
    - L0ne_w0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_party.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_08mob", scope: :shared, unique_name: "force_08mob#party"}]

  @death_event "force_08mob#party::OnMyMobDead"

  @scattered_monsters [
    {1446, "Injustice", 5},
    {1453, "Raydric Archer", 1},
    {1554, "Nightmare Terror", 5},
    {1522, "Ancient Mummy", 6},
    {1479, "Skel Prisoner", 10},
    {1422, "Hunter Fly", 5}
  ]

  @impl true
  def on_event("OnEnable", ctx) do
    ctx =
      ctx
      |> place_monster(1438, "Khalitzburg", {172, 154})
      |> place_monster(1576, "Ghostring", {174, 145})
      |> place_monster(1456, "Chimera", {174, 145})

    for {mob_id, name, amount} <- @scattered_monsters, _ <- 1..amount, reduce: ctx do
      ctx -> place_monster(ctx, mob_id, name, {Enum.random(162..184), Enum.random(122..185)})
    end
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, "force_1-2", @death_event)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, "force_1-2", @death_event) < 1, do: clear_room(ctx), else: ctx
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  defp place_monster(ctx, mob_id, name, cell) do
    summon_mob(ctx,
      mob_id: mob_id,
      map: "force_1-2",
      at: cell,
      name: name,
      event: @death_event
    )
  end

  defp clear_room(ctx) do
    ctx
    |> donpcevent("arena_p::On09_Start")
    |> donpcevent("Slipslowrun#party::On08_End")
    |> set_server_var("arn_partyc", get_server_var(ctx, "arn_partyc", 0) + 1)
  end
end
