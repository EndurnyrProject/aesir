defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Arena do
  @moduledoc """
  Controls the level 50 solo course.

  ## Behavior

  - Closes the gates and starts the first wave and the guide timer.
  - Opens the next passage as each room clears and removes monsters on reset.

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
    spawn: [%{name: "arena", scope: :shared, unique_name: "arena#50"}]

  @impl true
  def on_talk(ctx), do: on_event("OnReset_01", ctx)

  @impl true
  def on_event("OnReset_01", ctx) do
    ctx
    |> donpcevent("force_01ex#50::OnReset")
    |> donpcevent("force_02start#50::OnEnable")
    |> enablenpc("force_01_02#50")
    |> enablenpc("force_02_03#50")
  end

  def on_event("OnReset_02", ctx),
    do: ctx |> donpcevent("force_02mob#50::OnReset") |> donpcevent("force_03start#50::OnEnable")

  def on_event("OnReset_03", ctx) do
    ctx
    |> enablenpc("force_03_04#50")
    |> donpcevent("force_04start#50::OnEnable")
    |> donpcevent("force_03ex#50::OnReset")
  end

  def on_event("OnReset_04", ctx) do
    ctx
    |> enablenpc("force_04_05#50")
    |> donpcevent("force_05start#50::OnEnable")
    |> donpcevent("force_04ex#50::OnReset")
  end

  def on_event("OnReset_05", ctx) do
    ctx
    |> enablenpc("force_05_06#50")
    |> donpcevent("force_06start#50::OnEnable")
    |> donpcevent("force_05ex#50::OnReset")
  end

  def on_event("OnReset_06", ctx) do
    ctx
    |> enablenpc("force_06_07#50")
    |> donpcevent("force_07start#50::OnEnable")
    |> donpcevent("force_06ex#50::OnReset")
  end

  def on_event("OnReset_07", ctx) do
    ctx
    |> enablenpc("force_07_08#50")
    |> donpcevent("force_07ex#50::OnReset")
    |> donpcevent("force_08start#50::OnEnable")
  end

  def on_event("OnReset_08", ctx),
    do: ctx |> donpcevent("force_09start#50::OnEnable") |> enablenpc("force_08_09#50")

  def on_event("OnReset_09", ctx), do: enablenpc(ctx, "force_exit#50")

  def on_event("OnStart", ctx) do
    ctx
    |> disablenpc("force_01_02#50")
    |> disablenpc("force_02_03#50")
    |> disablenpc("force_03_04#50")
    |> disablenpc("force_04_05#50")
    |> disablenpc("force_05_06#50")
    |> disablenpc("force_06_07#50")
    |> disablenpc("force_07_08#50")
    |> disablenpc("force_08_09#50")
    |> disablenpc("force_exit#50")
    |> donpcevent("Heel and Toe#arena::OnTimerOff")
    |> reset_waves()
    |> enablenpc("force_08_01#50")
    |> donpcevent("force_01start#50::OnEnable")
    |> donpcevent("Heel and Toe#arena::OnStart")
  end

  def on_event("OnReset_All", ctx), do: reset_waves(ctx)

  defp reset_waves(ctx) do
    ctx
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
  end
end
