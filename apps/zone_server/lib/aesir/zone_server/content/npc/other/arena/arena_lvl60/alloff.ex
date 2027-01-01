defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Alloff do
  @moduledoc """
  Clears the level 60 solo course.

  ## Behavior

  - Sets a 6-minute record when no time has been recorded.
  - Sends remaining players out, clears the waves, stops the timers and closes the gates.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "alloff", scope: :shared, unique_name: "alloff#60"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> mapwarp("force_2-1", "prt_are_in", 126, 139, 0, 0)
    |> donpcevent("force_01mob#60::OnReset")
    |> donpcevent("force_02mob#60::OnReset")
    |> donpcevent("force_03mob#60::OnReset")
    |> donpcevent("force_04mob#60::OnReset")
    |> donpcevent("force_05mob#60::OnReset")
    |> donpcevent("force_06mob#60::OnReset")
    |> donpcevent("force_07mob#60::OnReset")
    |> donpcevent("force_09mob#60::OnReset")
    |> donpcevent("force_01ex#60::OnReset")
    |> donpcevent("force_03ex#60::OnReset")
    |> donpcevent("force_04ex#60::OnReset")
    |> donpcevent("force_05ex#60::OnReset")
    |> donpcevent("force_06ex#60::OnReset")
    |> donpcevent("force_09ex#60::OnReset")
    |> donpcevent("Minilover#arena::OnTimerOff")
    |> disablenpc("Minilover#arena")
    |> disablenpc("force_01_02#60")
    |> disablenpc("force_02_03#60")
    |> disablenpc("force_03_04#60")
    |> disablenpc("force_04_05#60")
    |> disablenpc("force_05_06#60")
    |> disablenpc("force_06_07#60")
    |> disablenpc("force_07_08#60")
    |> disablenpc("force_08_09#60")
    |> disablenpc("force_exit#60")
    |> disablenpc("arena#60")
    |> donpcevent("#arn_timer_60::OnStop")
    |> enablenpc("Minilover#arena")
    |> enablenpc("arena#60")
  end

  def on_event("OnInit", ctx) do
    if get_server_var(ctx, "top_60min", 0) == 0 and get_server_var(ctx, "top_60sec", 0) == 0 do
      set_server_var(ctx, "top_60min", 6)
    else
      ctx
    end
  end
end
