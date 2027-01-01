defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force03mob do
  @moduledoc """
  Monster wave of the third of the three opening rooms in the Izlude party arena.

  ## Behavior

  - Fills the room with Mermen, Wind Ghosts, Deviruchis and Wanderers when a party enters.
  - Removes the surviving monsters without clearing the room when the arena resets.
  - Once every monster is dead, opens the portal back to the central hall and announces it.
  - Counts the cleared room; the third opening room to fall also opens the fourth room.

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
    spawn: [%{name: "force_03mob", scope: :shared, unique_name: "force_03mob#party"}]

  @death_event "force_03mob#party::OnMyMobDead"

  @monsters [
    {1451, "Merman", [{89, 81}, {90, 81}, {91, 81}, {92, 81}, {93, 81}]},
    {1450, "Wind Ghost", [{96, 85}, {98, 85}, {100, 85}, {102, 85}, {104, 85}]},
    {1433, "Deviruchi",
     [
       {88, 79},
       {90, 79},
       {92, 79},
       {94, 79},
       {96, 79},
       {98, 79},
       {100, 79},
       {102, 79},
       {104, 79},
       {106, 79},
       {108, 79},
       {110, 79}
     ]},
    {1490, "Wanderer", [{91, 86}, {108, 86}, {91, 69}, {108, 69}]}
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
    ctx =
      ctx
      |> enablenpc("force_03_00")
      |> donpcevent("Slipslowrun#party::On03_End")
      |> set_server_var("arn_partyc", get_server_var(ctx, "arn_partyc", 0) + 1)

    if get_server_var(ctx, "arn_partyc", 0) == 3, do: open_fourth_room(ctx), else: ctx
  end

  defp open_fourth_room(ctx) do
    ctx
    |> donpcevent("Slipslowrun#party::On04_Start")
    |> enablenpc("force_03_04")
    |> enablenpc("force_04start#party")
  end
end
