defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force02mob do
  @moduledoc """
  Monster wave of the second of the three opening rooms in the Izlude party arena.

  ## Behavior

  - Fills the room with Penomenas, Jokers, Bathories and Arclouses when a party enters.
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
    spawn: [%{name: "force_02mob", scope: :shared, unique_name: "force_02mob#party"}]

  @death_event "force_02mob#party::OnMyMobDead"

  @monsters [
    {1441, "Penomena", [{163, 36}, {184, 36}, {184, 16}, {163, 16}]},
    {1437, "Joker", [{171, 37}, {177, 37}, {184, 29}, {184, 22}, {177, 16}, {170, 16}]},
    {1525, "Bathory",
     [
       {169, 28},
       {171, 28},
       {173, 28},
       {175, 28},
       {177, 28},
       {177, 23},
       {175, 23},
       {173, 23},
       {171, 23},
       {169, 23}
     ]},
    {1477, "Arclouse",
     [
       {187, 30},
       {187, 30},
       {187, 30},
       {187, 22},
       {187, 22},
       {187, 22},
       {173, 40},
       {173, 40},
       {181, 25},
       {181, 25}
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
    ctx =
      ctx
      |> enablenpc("force_02_00")
      |> donpcevent("Slipslowrun#party::On02_End")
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
