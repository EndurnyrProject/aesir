defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Arena do
  @moduledoc """
  Controls the level 60 solo course.

  ## Behavior

  - Closes the gates and starts the first wave and the guide timer.
  - Opens the next passage as each room clears and removes monsters on reset.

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
    spawn: [%{name: "arena", scope: :shared, unique_name: "arena#60"}]

  @impl true
  def on_talk(ctx), do: on_event("OnReset_01", ctx)

  @impl true
  def on_event("OnReset_01", ctx) do
    ctx
    |> donpcevent("force_01ex#60::OnReset")
    |> donpcevent("force_01mob#60::OnReset")
    |> donpcevent("force_02start#60::OnEnable")
    |> enablenpc("force_01_02#60")
    |> enablenpc("force_02_03#60")
  end

  def on_event("OnReset_02", ctx),
    do: ctx |> donpcevent("force_02mob#60::OnReset") |> donpcevent("force_03start#60::OnEnable")

  def on_event("OnReset_03", ctx) do
    ctx
    |> enablenpc("force_03_04#60")
    |> donpcevent("force_04start#60::OnEnable")
    |> donpcevent("force_03ex#60::OnReset")
  end

  def on_event("OnReset_04", ctx) do
    ctx
    |> enablenpc("force_04_05#60")
    |> donpcevent("force_05start#60::OnEnable")
    |> donpcevent("force_04ex#60::OnReset")
  end

  def on_event("OnReset_05", ctx) do
    ctx
    |> enablenpc("force_05_06#60")
    |> donpcevent("force_06start#60::OnEnable")
    |> donpcevent("force_05ex#60::OnReset")
    |> donpcevent("force_05mob#60::OnReset")
  end

  def on_event("OnReset_06", ctx) do
    ctx
    |> enablenpc("force_06_07#60")
    |> donpcevent("force_07start#60::OnEnable")
    |> donpcevent("force_06ex#60::OnReset")
    |> donpcevent("force_06mob#60::OnReset")
  end

  def on_event("OnReset_07", ctx),
    do: ctx |> enablenpc("force_07_08#60") |> donpcevent("force_08start#60::OnEnable")

  def on_event("OnReset_08", ctx),
    do: ctx |> donpcevent("force_09start#60::OnEnable") |> enablenpc("force_08_09#60")

  def on_event("OnReset_09", ctx), do: enablenpc(ctx, "force_exit#60")

  def on_event("OnStart", ctx) do
    ctx
    |> disablenpc("force_01_02#60")
    |> disablenpc("force_02_03#60")
    |> disablenpc("force_03_04#60")
    |> disablenpc("force_04_05#60")
    |> disablenpc("force_05_06#60")
    |> disablenpc("force_06_07#60")
    |> disablenpc("force_07_08#60")
    |> disablenpc("force_08_09#60")
    |> disablenpc("force_exit#60")
    |> donpcevent("Minilover#arena::OnTimerOff")
    |> reset_waves()
    |> enablenpc("force_08_01#60")
    |> donpcevent("force_01start#60::OnEnable")
    |> donpcevent("Minilover#arena::OnStart")
  end

  def on_event("OnReset_All", ctx), do: reset_waves(ctx)

  defp reset_waves(ctx) do
    ctx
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
  end
end
