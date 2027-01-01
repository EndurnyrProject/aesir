defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force04mob do
  @moduledoc """
  Monster wave of the fourth room in the Izlude party arena.

  ## Behavior

  - Fills the room with Penomenas, Ride Words, Wraith Deads and Assaulters when a party enters.
  - Removes the surviving monsters without clearing the room when the arena resets.
  - Once every monster is dead, opens the portals back to the third room and on to the fifth,
    arms the fifth wave and announces it. The arena's progress counter does not change.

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
    spawn: [%{name: "force_04mob", scope: :shared, unique_name: "force_04mob#party"}]

  @death_event "force_04mob#party::OnMyMobDead"

  @monsters [
    {1441, "Penomena", [{174, 78}, {184, 78}, {184, 68}, {174, 68}]},
    {1478, "Ride Word",
     [{169, 87}, {170, 87}, {171, 87}, {172, 87}, {169, 77}, {170, 77}, {171, 77}, {172, 77}]},
    {1566, "Wraith Dead", [{183, 83}, {183, 80}, {183, 73}, {183, 70}, {179, 77}]},
    {1364, "Assaulter", [{169, 72}, {171, 72}, {173, 72}, {175, 72}, {177, 72}]}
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
    |> enablenpc("force_04_03")
    |> enablenpc("force_03_05")
    |> enablenpc("force_05start#party")
    |> donpcevent("Slipslowrun#party::On04_End1")
  end
end
