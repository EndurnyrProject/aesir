defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force07mob do
  @moduledoc """
  Monster wave of the seventh room in the Izlude party arena.

  ## Behavior

  - Fills the room with Greatest Generals, Khalitzburgs, an Executioner and a Chimera when a
    party enters.
  - Removes the surviving monsters without clearing the room when the arena resets.
  - Once every monster is dead, opens the way to the eighth room, announces it and advances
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
    spawn: [%{name: "force_07mob", scope: :shared, unique_name: "force_07mob#party"}]

  @death_event "force_07mob#party::OnMyMobDead"

  @monsters [
    {1541, "Greatest General",
     [
       {104, 134},
       {104, 136},
       {104, 137},
       {104, 139},
       {111, 134},
       {111, 136},
       {111, 137},
       {111, 139}
     ]},
    {1438, "Khalitzburg", [{98, 122}, {90, 119}]},
    {1487, "Executioner", [{98, 122}]},
    {1456, "Chimera", [{108, 140}]}
  ]

  @impl true
  def on_event("OnEnable", ctx) do
    for {mob_id, name, cells} <- @monsters, cell <- cells, reduce: ctx do
      ctx ->
        summon_mob(ctx,
          mob_id: mob_id,
          map: "force_1-2",
          at: cell,
          name: name,
          event: @death_event
        )
    end
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, "force_1-2", @death_event)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, "force_1-2", @death_event) < 1, do: clear_room(ctx), else: ctx
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  defp clear_room(ctx) do
    ctx
    |> donpcevent("arena_p::On08_Start")
    |> donpcevent("Slipslowrun#party::On07_End")
    |> set_server_var("arn_partyc", get_server_var(ctx, "arn_partyc", 0) + 1)
  end
end
