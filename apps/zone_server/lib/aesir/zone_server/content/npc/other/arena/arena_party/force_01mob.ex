defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force01mob do
  @moduledoc """
  Monster wave of the first of the three opening rooms in the Izlude party arena.

  ## Behavior

  - Fills the room with Clock Tower monsters, Penomenas, Ancient Worms and Incubi when a party
    enters.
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
    spawn: [%{name: "force_01mob", scope: :shared, unique_name: "force_01mob#party"}]

  @death_event "force_01mob#party::OnMyMobDead"

  @monsters [
    {1441, "Penomena", [{15, 35}, {35, 35}, {15, 15}, {35, 15}]},
    {1528, "Clock",
     [{15, 25}, {17, 25}, {19, 25}, {21, 25}, {15, 25}, {17, 25}, {19, 25}, {21, 25}]},
    {1476, "Alarm", [{15, 30}, {17, 22}, {19, 32}, {21, 22}]},
    {1527, "Clock Tower Keeper", [{26, 33}, {26, 33}]},
    {1567, "Ancient Worm", [{26, 14}, {30, 27}, {29, 25}, {26, 14}]},
    {1580, "Incubus", [{33, 26}, {29, 28}, {33, 20}, {33, 30}]}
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
      |> enablenpc("force_01_00")
      |> donpcevent("Slipslowrun#party::On01_End")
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
