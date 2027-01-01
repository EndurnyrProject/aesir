defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.ArenaAco1 do
  @moduledoc """
  Opens the rooms of the Acolyte Arena course for Acolytes.

  ## Behavior

  - Starts the course host, which runs the time limit.
  - As each room is cleared, opens the gate to the next one and readies its monsters.
  - Clearing the second room also removes the Drops left in it.
  - Opens the way out once the last room is cleared.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc, scope: :shared, spawn: [%{name: "arena_aco1", scope: :shared}]

  @impl true
  def on_talk(ctx), do: on_event("OnStart", ctx)

  @impl true
  def on_event("OnStart", ctx), do: donpcevent(ctx, "Trocco#aco1::OnEnable")

  def on_event("OnReset_01", ctx),
    do: ctx |> enablenpc("force_01_02#aco") |> enablenpc("force_02start#aco")

  def on_event("OnReset_02", ctx) do
    ctx
    |> donpcevent("force_02mob#aco::OnReset")
    |> enablenpc("force_02_03#aco")
    |> enablenpc("force_03start#aco")
  end

  def on_event("OnReset_03", ctx),
    do: ctx |> enablenpc("force_03_04#aco") |> enablenpc("force_04start#aco")

  def on_event("OnReset_04", ctx),
    do: ctx |> enablenpc("force_04_05#aco") |> enablenpc("force_05start#aco")

  def on_event("OnReset_05", ctx),
    do: ctx |> enablenpc("force_05_06#aco") |> enablenpc("force_06start#aco")

  def on_event("OnReset_06", ctx),
    do: ctx |> enablenpc("force_06_07#aco") |> enablenpc("force_07start#aco")

  def on_event("OnReset_07", ctx),
    do: ctx |> enablenpc("force_07_08#aco") |> enablenpc("force_08start#aco")

  def on_event("OnReset_08", ctx),
    do: ctx |> enablenpc("force_08_09#aco") |> enablenpc("force_09start#aco")

  def on_event("OnReset_09", ctx), do: enablenpc(ctx, "force_exit#aco")
end
