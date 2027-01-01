defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force05mob do
  @moduledoc """
  Monster wave of the fifth room in the Izlude party arena.

  ## Behavior

  - Fills the room with Penomenas, Stings and Cramps when a party enters.
  - Removes the surviving monsters without clearing the room when the arena resets.
  - Once every monster is dead, opens the way to the sixth room and announces it. The arena's
    progress counter does not change.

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
    spawn: [%{name: "force_05mob", scope: :shared, unique_name: "force_05mob#party"}]

  @death_event "force_05mob#party::OnMyMobDead"

  @monsters [
    {1441, "Penomena", [{25, 68}, {36, 68}, {16, 88}, {15, 78}]},
    {1489, "Sting",
     [
       {33, 88},
       {29, 87},
       {25, 81},
       {25, 78},
       {25, 72},
       {29, 70},
       {21, 70},
       {19, 76},
       {19, 83},
       {23, 89}
     ]},
    {1570, "Cramp",
     [
       {22, 85},
       {23, 85},
       {24, 85},
       {23, 86},
       {22, 86},
       {22, 71},
       {22, 72},
       {23, 71},
       {23, 72},
       {24, 71}
     ]}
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
    |> donpcevent("arena_p::On06_Start")
    |> donpcevent("Slipslowrun#party::On05_End2")
  end
end
