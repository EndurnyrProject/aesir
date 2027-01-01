defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.ForceExitmob do
  @moduledoc """
  Farewell crowd near the exit of the Izlude party arena.

  ## Behavior

  - Summons 29 monsters with joke names on one cell as the party heads for the exit.
  - Removes the survivors when the arena resets.
  - Defeating them has no effect; the exit is already open.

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
    spawn: [%{name: "force_exitmob", scope: :shared, unique_name: "force_exitmob#party"}]

  @death_event "force_exitmob#party::OnMyMobDead"

  @monsters [
    {1393, "Farewell"},
    {1543, "I hate you"},
    {1472, "I like chocolate"},
    {1472, "You like it, huh?"},
    {1420, "Sorry"},
    {1562, "Tristram II"},
    {1468, "I am hungry"},
    {1419, "Bye"},
    {1394, "Take care"},
    {1578, "Sexy Body"},
    {1471, "Pressure"},
    {1491, "Take it easy"},
    {1555, "Are you gonna hurt me?"},
    {1428, "Merchant"},
    {1472, "Ms. Kim"},
    {1472, "Martial Art"},
    {1420, "Part-timer"},
    {1562, "Boss"},
    {1474, "Old Yellow Box"},
    {1419, "Bat"},
    {1394, "Extra"},
    {1578, "Milk Merchant"},
    {1471, "Darling"},
    {1491, "Oh noes!"},
    {1566, "I am not a Wraith"},
    {1566, "Mom Wraith"},
    {1566, "Dad Wraith"},
    {1478, "Book[3]"},
    {1478, "Exchange Diary"}
  ]

  @impl true
  def on_event("OnEnable", ctx) do
    Enum.reduce(@monsters, ctx, fn {mob_id, name}, ctx ->
      summon_mob(ctx,
        mob_id: mob_id,
        map: "force_1-2",
        at: {95, 177},
        name: name,
        event: @death_event
      )
    end)
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, "force_1-2", @death_event)

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
