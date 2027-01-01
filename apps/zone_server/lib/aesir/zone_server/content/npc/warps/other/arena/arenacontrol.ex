defmodule Aesir.ZoneServer.Content.Npc.Warps.Other.Arena.Arenacontrol do
  @moduledoc """
  Controls the Izlude Arena entrance.

  ## Behavior

  - Requires GM level 99 and the control password to enable or disable the entrance.

  ## Credits

  - Original from rAthena, authors and contributors:
    - SinSloth, MasterOfMuppets, Lupus and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "sec_in02",
        x: 79,
        y: 180,
        dir: 3,
        sprite: 81,
        name: "",
        scope: :shared,
        unique_name: "#arenacontrol"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc

  @impl true
  def on_talk(ctx) do
    case FGmNpc.call(ctx, [1357, 0]) do
      {ctx, 1} -> control_panel(ctx)
      {ctx, 0} -> ctx |> mes("Closing control panel.") |> close()
      {ctx, _} -> ctx |> mes("Error!") |> close()
    end
  end

  defp control_panel(ctx) do
    {ctx, choice} =
      ctx
      |> mes("Opening Control Panel")
      |> mes("' A - R - E - N - A '")
      |> next()
      |> mes("Please select a")
      |> mes("state for the arena.")
      |> next()
      |> select(["Open.", "Closed."])

    case choice do
      1 ->
        ctx
        |> mes("Currently")
        |> mes("opening arena.")
        |> specialeffect(:enhance)
        |> enablenpc("welcome_arena")
        |> close()

      2 ->
        ctx
        |> mes("Currently")
        |> mes("closing arena.")
        |> specialeffect(:exit)
        |> disablenpc("welcome_arena")
        |> close()

      _ ->
        ctx
    end
  end
end
