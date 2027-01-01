defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Alloff do
  @moduledoc """
  Clears the level 80 solo course.

  ## Behavior

  - Sets a 8-minute record when no time has been recorded.
  - Sends remaining players out, clears the waves, stops the timers and closes the gates.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl80.txt
  - LLM-assisted Elixir refactor
  - Corrected the reset warp from the level 50 room (126,190) to this stage's timeout room.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "alloff", scope: :shared, unique_name: "alloff#80"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> mapwarp("force_4-1", "prt_are_in", 178, 190, 0, 0)
    |> donpcevent("force_01mob#80::OnReset")
    |> donpcevent("force_02mob#80::OnReset")
    |> donpcevent("force_03mob#80::OnReset")
    |> donpcevent("force_04mob#80::OnReset")
    |> donpcevent("force_05mob#80::OnReset")
    |> donpcevent("force_06mob#80::OnReset")
    |> donpcevent("force_07mob#80::OnReset")
    |> donpcevent("force_09mob#80::OnReset")
    |> donpcevent("force_01ex#80::OnReset")
    |> donpcevent("force_03ex#80::OnReset")
    |> donpcevent("force_04ex#80::OnReset")
    |> donpcevent("force_05ex#80::OnReset")
    |> donpcevent("force_07ex#80::OnReset")
    |> donpcevent("force_09ex#80::OnReset")
    |> donpcevent("Octus#arena::OnTimerOff")
    |> disablenpc("Octus#arena")
    |> disablenpc("force_01_02#80")
    |> disablenpc("force_02_03#80")
    |> disablenpc("force_03_04#80")
    |> disablenpc("force_04_05#80")
    |> disablenpc("force_05_06#80")
    |> disablenpc("force_06_07#80")
    |> disablenpc("force_07_08#80")
    |> disablenpc("force_08_09#80")
    |> disablenpc("force_exit#80")
    |> disablenpc("arena#80")
    |> donpcevent("#arn_timer_80::OnStop")
    |> enablenpc("Octus#arena")
    |> enablenpc("arena#80")
  end

  def on_event("OnInit", ctx) do
    if get_server_var(ctx, "top_80min", 0) == 0 and get_server_var(ctx, "top_80sec", 0) == 0 do
      set_server_var(ctx, "top_80min", 8)
    else
      ctx
    end
  end
end
