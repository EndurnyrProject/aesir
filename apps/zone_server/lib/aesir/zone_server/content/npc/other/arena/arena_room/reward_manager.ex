defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.RewardManager do
  @moduledoc """
  Lets a GM hide or show the Teleporter to the Izlude Arena reward room.

  ## Behavior

  - Requires GM level 99 and the control password.
  - Disables or enables the Teleporter in the waiting room.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_room.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "sec_in02",
        x: 79,
        y: 171,
        dir: 3,
        sprite: 802,
        name: "Reward Manager",
        scope: :shared,
        unique_name: "Reward Manager#arena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc

  @impl true
  def on_talk(ctx) do
    case FGmNpc.call(ctx, [1357, 0]) do
      {ctx, -1} -> say_and_close(ctx, "Command has been canceled.")
      {ctx, 0} -> say_and_close(ctx, "Password is incorrect.")
      {ctx, _} -> teleporter_menu(ctx)
    end
  end

  defp teleporter_menu(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Reward Manager]")
      |> mes("You have chosen to hide the teleporter NPC.")
      |> next()
      |> select(["Cancel", "Yes", "Turn on"])

    case choice do
      1 ->
        say_and_close(ctx, "You have canceled the command.")

      2 ->
        ctx
        |> mes("[Reward Manager]")
        |> mes("NPC has been hidden.")
        |> disablenpc("Teleporter#arena")
        |> close()

      3 ->
        ctx
        |> mes("[Reward Manager]")
        |> mes("NPC has been enabled.")
        |> enablenpc("Teleporter#arena")
        |> close()

      _ ->
        ctx
    end
  end

  defp say_and_close(ctx, line) do
    ctx |> mes("[Reward Manager]") |> mes(line) |> close()
  end
end
