defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Alloff do
  @moduledoc """
  Clears the level 50 solo course.

  ## Behavior

  - Sets a 5-minute record when no time has been recorded.
  - Sends remaining players out, clears the waves, stops the timers and closes the gates.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl50.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "alloff", scope: :shared, unique_name: "alloff#50"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> mapwarp("force_1-1", "prt_are_in", 126, 190, 0, 0)
    |> donpcevent("force_01mob#50::OnReset")
    |> donpcevent("force_02mob#50::OnReset")
    |> donpcevent("force_03mob#50::OnReset")
    |> donpcevent("force_04mob#50::OnReset")
    |> donpcevent("force_05mob#50::OnReset")
    |> donpcevent("force_06mob#50::OnReset")
    |> donpcevent("force_07mob#50::OnReset")
    |> donpcevent("force_09mob#50::OnReset")
    |> donpcevent("force_01ex#50::OnReset")
    |> donpcevent("force_03ex#50::OnReset")
    |> donpcevent("force_04ex#50::OnReset")
    |> donpcevent("force_05ex#50::OnReset")
    |> donpcevent("force_06ex#50::OnReset")
    |> donpcevent("force_07ex#50::OnReset")
    |> donpcevent("force_09ex#50::OnReset")
    |> donpcevent("Heel and Toe#arena::OnTimerOff")
    |> disablenpc("Heel and Toe#arena")
    |> disablenpc("force_01_02#50")
    |> disablenpc("force_02_03#50")
    |> disablenpc("force_03_04#50")
    |> disablenpc("force_04_05#50")
    |> disablenpc("force_05_06#50")
    |> disablenpc("force_06_07#50")
    |> disablenpc("force_07_08#50")
    |> disablenpc("force_08_09#50")
    |> disablenpc("force_exit#50")
    |> disablenpc("arena#50")
    |> donpcevent("#arn_timer_50::OnStop")
    |> enablenpc("Heel and Toe#arena")
    |> enablenpc("arena#50")
  end

  def on_event("OnInit", ctx) do
    if get_server_var(ctx, "top_50min", 0) == 0 and get_server_var(ctx, "top_50sec", 0) == 0 do
      set_server_var(ctx, "top_50min", 5)
    else
      ctx
    end
  end
end
