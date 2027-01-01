defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Arena do
  @moduledoc """
  Controls the level 80 solo course.

  ## Behavior

  - Closes the gates and starts the first wave and the guide timer.
  - Opens the next passage as each room clears and removes monsters on reset.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl80.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "arena", scope: :shared, unique_name: "arena#80"}]

  @impl true
  def on_talk(ctx), do: on_event("OnReset_01", ctx)

  @impl true
  def on_event("OnReset_01", ctx) do
    ctx
    |> donpcevent("force_01ex#80::OnReset")
    |> donpcevent("force_02start#80::OnEnable")
    |> enablenpc("force_01_02#80")
  end

  def on_event("OnReset_02", ctx) do
    ctx
    |> donpcevent("force_02mob#80::OnReset")
    |> donpcevent("force_03start#80::OnEnable")
    |> enablenpc("force_02_03#80")
  end

  def on_event("OnReset_03", ctx) do
    ctx
    |> enablenpc("force_03_04#80")
    |> donpcevent("force_04start#80::OnEnable")
    |> donpcevent("force_03ex#80::OnReset")
  end

  def on_event("OnReset_04", ctx) do
    ctx
    |> enablenpc("force_04_05#80")
    |> donpcevent("force_05start#80::OnEnable")
    |> donpcevent("force_04ex#80::OnReset")
  end

  def on_event("OnReset_05", ctx) do
    ctx
    |> enablenpc("force_05_06#80")
    |> donpcevent("force_06start#80::OnEnable")
    |> donpcevent("force_05ex#80::OnReset")
  end

  def on_event("OnReset_06", ctx),
    do: ctx |> enablenpc("force_06_07#80") |> donpcevent("force_07start#80::OnEnable")

  def on_event("OnReset_07", ctx) do
    ctx
    |> enablenpc("force_07_08#80")
    |> donpcevent("force_07ex#80::OnReset")
    |> donpcevent("force_08start#80::OnEnable")
  end

  def on_event("OnReset_08", ctx),
    do: ctx |> donpcevent("force_09start#80::OnEnable") |> enablenpc("force_08_09#80")

  def on_event("OnReset_09", ctx), do: enablenpc(ctx, "force_exit#80")

  def on_event("OnStart", ctx) do
    ctx
    |> disablenpc("force_01_02#80")
    |> disablenpc("force_02_03#80")
    |> disablenpc("force_03_04#80")
    |> disablenpc("force_04_05#80")
    |> disablenpc("force_05_06#80")
    |> disablenpc("force_06_07#80")
    |> disablenpc("force_07_08#80")
    |> disablenpc("force_08_09#80")
    |> disablenpc("force_exit#80")
    |> donpcevent("Octus#arena::OnTimerOff")
    |> reset_waves()
    |> enablenpc("force_08_01#80")
    |> donpcevent("force_01start#80::OnEnable")
    |> donpcevent("Octus#arena::OnStart")
  end

  def on_event("OnReset_All", ctx), do: reset_waves(ctx)

  defp reset_waves(ctx) do
    ctx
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
  end
end
