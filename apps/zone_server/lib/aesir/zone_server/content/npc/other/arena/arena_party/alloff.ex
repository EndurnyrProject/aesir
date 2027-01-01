defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Alloff do
  @moduledoc """
  Clears the Party Arena stage.

  ## Behavior

  - Sets a 10-minute record when no time has been recorded.
  - Sends remaining players out, clears the monsters, readies the first three rooms, closes
    the gates and stops the timers.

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
  - Fixed where remaining players are sent: the original uses `126,139`, the level 60 failure
    room. Every other failure path of this script uses `177,138`, next to the party's staff.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "alloff", scope: :shared, unique_name: "alloff#pt"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> mapwarp("force_1-2", "prt_are_in", 177, 138, 0, 0)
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
    |> disablenpc("arena_p")
    |> donpcevent("Slipslowrun#party::OnTimerOff")
    |> disablenpc("Slipslowrun#party")
    |> disablenpc("arn_warp_pt")
    |> set_server_var("arn_partywait", 0)
    |> set_server_var("arn_partyc", 0)
    |> donpcevent("#arn_timer_pt::OnStop")
    |> enablenpc("Slipslowrun#party")
    |> enablenpc("arena_p")
  end

  def on_event("OnInit", ctx) do
    if get_server_var(ctx, "top_ptmin", 0) == 0 and get_server_var(ctx, "top_ptsec", 0) == 0 do
      set_server_var(ctx, "top_ptmin", 10)
    else
      ctx
    end
  end
end
