defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.ArenaP do
  @moduledoc """
  Prepares the Party Arena battle map and opens its later rooms.

  ## Behavior

  - At the start of a battle, moves out anyone left on the map, closes the gates, readies
    the first three rooms, clears the monsters and starts the battle timer.
  - Opens the gate to the next room and readies it as rooms are cleared.
  - Opens the way out once the boss is defeated.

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

  use Aesir.ZoneServer.Npc, scope: :shared, spawn: [%{name: "arena_p", scope: :shared}]

  @impl true
  def on_talk(ctx), do: on_event("OnStart", ctx)

  @impl true
  def on_event("OnStart", ctx) do
    ctx
    |> mapwarp("force_1-2", "prt_are_in", 177, 138)
    |> disablenpc("force_01_00")
    |> disablenpc("force_02_00")
    |> disablenpc("force_03_00")
    |> disablenpc("force_03_05")
    |> disablenpc("force_03_04")
    |> disablenpc("force_04_03")
    |> disablenpc("force_05_03")
    |> disablenpc("force_05_06")
    |> disablenpc("force_06_07")
    |> disablenpc("force_07_08")
    |> disablenpc("force_08_09")
    |> disablenpc("force_09_10")
    |> disablenpc("force_10_09")
    |> disablenpc("force_09_exit")
    |> enablenpc("force_01start#party")
    |> enablenpc("force_02start#party")
    |> enablenpc("force_03start#party")
    |> disablenpc("force_04start#party")
    |> disablenpc("force_05start#party")
    |> disablenpc("force_06start#party")
    |> disablenpc("force_07start#party")
    |> disablenpc("force_08start#party")
    |> disablenpc("force_09start#party")
    |> disablenpc("force_10start#party")
    |> disablenpc("force_exit#party")
    |> clear_monsters()
    |> donpcevent("Slipslowrun#party::OnStart")
    |> set_server_var("arn_partyc", 0)
    |> set_server_var("arn_partywait", 0)
  end

  def on_event("On04_Start", ctx),
    do: ctx |> enablenpc("force_03_04") |> enablenpc("force_04start#party")

  def on_event("On06_Start", ctx),
    do: ctx |> enablenpc("force_05_06") |> enablenpc("force_06start#party")

  def on_event("On07_Start", ctx),
    do: ctx |> enablenpc("force_06_07") |> enablenpc("force_07start#party")

  def on_event("On08_Start", ctx),
    do: ctx |> enablenpc("force_07_08") |> enablenpc("force_08start#party")

  def on_event("On09_Start", ctx),
    do: ctx |> enablenpc("force_08_09") |> enablenpc("force_09start#party")

  def on_event("On10_Start", ctx),
    do: ctx |> enablenpc("force_09_10") |> enablenpc("force_10start#party")

  def on_event("OnExit", ctx) do
    ctx |> enablenpc("force_10_09") |> enablenpc("force_09_exit") |> enablenpc("force_exit#party")
  end

  def on_event("OnReset", ctx), do: clear_monsters(ctx)

  defp clear_monsters(ctx) do
    ctx
    |> donpcevent("force_01mob#party::OnReset")
    |> donpcevent("force_02mob#party::OnReset")
    |> donpcevent("force_03mob#party::OnReset")
    |> donpcevent("force_04mob#party::OnReset")
    |> donpcevent("force_05mob#party::OnReset")
    |> donpcevent("force_06mob#party::OnReset")
    |> donpcevent("force_07mob#party::OnReset")
    |> donpcevent("force_08mob#party::OnReset")
    |> donpcevent("force_09mob#party::OnReset")
    |> donpcevent("force_10mob-1#party::OnReset")
    |> donpcevent("force_10mob-2#party::OnReset")
    |> donpcevent("force_exitmob#party::OnReset")
  end
end
