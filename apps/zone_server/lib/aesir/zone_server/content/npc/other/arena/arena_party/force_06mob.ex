defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force06mob do
  @moduledoc """
  Monster wave of the sixth room in the Izlude party arena.

  ## Behavior

  - Fills the room with Cloud Hermits, Shinobis, Tengus and Wicked Nymphs when a party enters.
  - Removes the surviving monsters without clearing the room when the arena resets.
  - Once every monster is dead, opens the way to the seventh room, announces it and advances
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
    spawn: [%{name: "force_06mob", scope: :shared, unique_name: "force_06mob#party"}]

  @death_event "force_06mob#party::OnMyMobDead"

  @monsters [
    {1531, "Cloud Hermit", [{19, 135}, {24, 135}, {28, 135}, {32, 135}]},
    {1560, "Shinobi", [{24, 127}, {27, 127}, {24, 128}, {27, 128}, {24, 129}, {27, 129}]},
    {1563, "Tengu", [{16, 140}, {16, 136}, {16, 132}, {16, 128}, {16, 124}, {16, 120}]},
    {1564, "Wicked Nymph", [{16, 140}, {16, 136}, {16, 132}, {16, 128}, {16, 124}, {16, 120}]}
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
    |> donpcevent("arena_p::On07_Start")
    |> donpcevent("Slipslowrun#party::On06_End")
    |> set_server_var("arn_partyc", get_server_var(ctx, "arn_partyc", 0) + 1)
  end
end
