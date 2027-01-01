defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Acolink do
  @moduledoc """
  Lets a GM open or close the portal to the Acolyte Class side of the arena lobby.

  ## Behavior

  - Requires GM level 99 and the control password; a wrong password ends silently.
  - Shows or hides the portal.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "arena_room",
        x: 195,
        y: 10,
        dir: 3,
        sprite: 802,
        name: "acolink",
        scope: :shared,
        unique_name: "acolink#arena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc

  @impl true
  def on_talk(ctx) do
    case FGmNpc.call(ctx, [1357, 0]) do
      {ctx, -1} -> cancel(ctx)
      {ctx, 0} -> ctx
      {ctx, _} -> portal_menu(ctx)
    end
  end

  defp portal_menu(ctx) do
    {ctx, choice} =
      ctx
      |> mes("This NPC opens and")
      |> mes("closes the Warp Portal")
      |> mes("to the Arena's Acolyte")
      |> mes("Class Mode. Choose")
      |> mes("an option from the menu.")
      |> next()
      |> select(["Cancel", "Warp ON", "Warp OFF"])

    case choice do
      1 ->
        cancel(ctx)

      2 ->
        ctx
        |> enablenpc("onlyaco#arena")
        |> mes("The Warp Portal")
        |> mes("will be opened shortly.")
        |> close()

      3 ->
        ctx
        |> disablenpc("onlyaco#arena")
        |> mes("The Warp Portal")
        |> mes("will be closed shortly.")
        |> close()

      _ ->
        ctx
    end
  end

  defp cancel(ctx), do: ctx |> mes("Command has") |> mes("been canceled.") |> close()
end
