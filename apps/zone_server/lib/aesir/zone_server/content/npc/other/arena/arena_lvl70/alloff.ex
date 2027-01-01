defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Alloff do
  @moduledoc """
  Clears the level 70 solo course.

  ## Behavior

  - Sets a 7-minute record when no time has been recorded.
  - Sends remaining players out, clears the waves, stops the timers and closes the gates.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl70.txt
  - LLM-assisted Elixir refactor
  - Corrected the reset warp from the level 50 room (126,190) to this stage's timeout room.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "alloff", scope: :shared, unique_name: "alloff#70"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> mapwarp("force_3-1", "prt_are_in", 126, 87, 0, 0)
    |> donpcevent("force_01mob#70::OnReset")
    |> donpcevent("force_02mob#70::OnReset")
    |> donpcevent("force_03mob#70::OnReset")
    |> donpcevent("force_04mob#70::OnReset")
    |> donpcevent("force_05mob#70::OnReset")
    |> donpcevent("force_06mob#70::OnReset")
    |> donpcevent("force_07mob#70::OnReset")
    |> donpcevent("force_09mob#70::OnReset")
    |> donpcevent("force_02ex#70::OnReset")
    |> donpcevent("force_03ex#70::OnReset")
    |> donpcevent("force_04ex#70::OnReset")
    |> donpcevent("force_05ex#70::OnReset")
    |> donpcevent("force_06ex#70::OnReset")
    |> donpcevent("force_07ex#70::OnReset")
    |> donpcevent("force_09ex#70::OnReset")
    |> donpcevent("Cadillac#arena::OnTimerOff")
    |> disablenpc("Cadillac#arena")
    |> disablenpc("force_01_02#70")
    |> disablenpc("force_02_03#70")
    |> disablenpc("force_03_04#70")
    |> disablenpc("force_04_05#70")
    |> disablenpc("force_05_06#70")
    |> disablenpc("force_06_07#70")
    |> disablenpc("force_07_08#70")
    |> disablenpc("force_08_09#70")
    |> disablenpc("force_exit#70")
    |> disablenpc("arena#70")
    |> donpcevent("#arn_timer_70::OnStop")
    |> enablenpc("Cadillac#arena")
    |> enablenpc("arena#70")
  end

  def on_event("OnInit", ctx) do
    if get_server_var(ctx, "top_70min", 0) == 0 and get_server_var(ctx, "top_70sec", 0) == 0 do
      set_server_var(ctx, "top_70min", 7)
    else
      ctx
    end
  end
end
