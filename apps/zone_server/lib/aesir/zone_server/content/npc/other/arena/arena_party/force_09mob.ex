defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force09mob do
  @moduledoc """
  Monster wave of the ninth room in the Izlude party arena.

  ## Behavior

  - Fills the room with Elders, Explosions, Lava Golems and Anolians when a party enters, and
    stores the wave size in a server variable.
  - Removes the surviving monsters without clearing the room when the arena resets.
  - Once every monster is dead, opens the way to the tenth room, announces it and advances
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
    spawn: [%{name: "force_09mob", scope: :shared, unique_name: "force_09mob#party"}]

  @death_event "force_09mob#party::OnMyMobDead"

  @monsters [
    {1573, "Elder", [{86, 180}, {86, 176}, {95, 183}, {94, 175}, {76, 178}]},
    {1532, "Explosion", [{84, 179}, {74, 181}, {73, 176}, {62, 178}, {68, 177}]},
    {1549, "Lava Golem", [{122, 177}, {112, 179}]},
    {1488, "Anolian", [{122, 178}, {121, 177}, {122, 177}]}
  ]

  @impl true
  def on_event("OnEnable", ctx), do: ctx |> summon_wave() |> set_server_var("force_09_pt", 15)

  def on_event("OnReset", ctx), do: killmonster(ctx, "force_1-2", @death_event)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, "force_1-2", @death_event) < 1, do: clear_room(ctx), else: ctx
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  defp summon_wave(ctx) do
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

  defp clear_room(ctx) do
    ctx
    |> donpcevent("arena_p::On10_Start")
    |> donpcevent("Slipslowrun#party::On09_End")
    |> set_server_var("arn_partyc", get_server_var(ctx, "arn_partyc", 0) + 1)
  end
end
