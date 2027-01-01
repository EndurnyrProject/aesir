defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Arena do
  @moduledoc """
  Controls the level 70 solo course.

  ## Behavior

  - Closes the gates and starts the first wave and the guide timer.
  - Opens the next passage as each room clears and removes monsters on reset.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl70.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "arena", scope: :shared, unique_name: "arena#70"}]

  @impl true
  def on_talk(ctx), do: on_event("OnReset_01", ctx)

  @impl true
  def on_event("OnReset_01", ctx),
    do: ctx |> donpcevent("force_02start#70::OnEnable") |> enablenpc("force_01_02#70")

  def on_event("OnReset_02", ctx) do
    ctx
    |> donpcevent("force_02ex#70::OnReset")
    |> donpcevent("force_03start#70::OnEnable")
    |> enablenpc("force_02_03#70")
  end

  def on_event("OnReset_03", ctx) do
    ctx
    |> enablenpc("force_03_04#70")
    |> donpcevent("force_04start#70::OnEnable")
    |> donpcevent("force_03ex#70::OnReset")
  end

  def on_event("OnReset_04", ctx) do
    ctx
    |> enablenpc("force_04_05#70")
    |> donpcevent("force_05start#70::OnEnable")
    |> donpcevent("force_04ex#70::OnReset")
  end

  def on_event("OnReset_05", ctx) do
    ctx
    |> enablenpc("force_05_06#70")
    |> donpcevent("force_06start#70::OnEnable")
    |> donpcevent("force_05ex#70::OnReset")
  end

  def on_event("OnReset_06", ctx) do
    ctx
    |> enablenpc("force_06_07#70")
    |> donpcevent("force_07start#70::OnEnable")
    |> donpcevent("force_06ex#70::OnReset")
  end

  def on_event("OnReset_07", ctx) do
    ctx
    |> enablenpc("force_07_08#70")
    |> donpcevent("force_07ex#70::OnReset")
    |> donpcevent("force_08start#70::OnEnable")
  end

  def on_event("OnReset_08", ctx),
    do: ctx |> donpcevent("force_09start#70::OnEnable") |> enablenpc("force_08_09#70")

  def on_event("OnReset_09", ctx), do: enablenpc(ctx, "force_exit#70")

  def on_event("OnStart", ctx) do
    ctx
    |> disablenpc("force_01_02#70")
    |> disablenpc("force_02_03#70")
    |> disablenpc("force_03_04#70")
    |> disablenpc("force_04_05#70")
    |> disablenpc("force_05_06#70")
    |> disablenpc("force_06_07#70")
    |> disablenpc("force_07_08#70")
    |> disablenpc("force_08_09#70")
    |> disablenpc("force_exit#70")
    |> donpcevent("Cadillac#arena::OnTimerOff")
    |> reset_waves()
    |> enablenpc("force_08_01#70")
    |> donpcevent("force_01start#70::OnEnable")
    |> donpcevent("Cadillac#arena::OnStart")
  end

  def on_event("OnReset_All", ctx), do: reset_waves(ctx)

  defp reset_waves(ctx) do
    ctx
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
  end
end
