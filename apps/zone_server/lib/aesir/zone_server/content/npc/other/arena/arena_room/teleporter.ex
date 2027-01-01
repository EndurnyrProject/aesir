defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.Teleporter do
  @moduledoc """
  Offers passage from the Arena lobby to the reward area.

  ## Behavior

  - On acceptance, waits for the player to close the dialogue before warping them.
  - On refusal, closes the dialogue without moving the player.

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
        map: "arena_room",
        x: 105,
        y: 93,
        dir: 5,
        sprite: 55,
        name: "Teleporter",
        scope: :shared,
        unique_name: "Teleporter#arena"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Teleporter]")
      |> mes("I can move you to the reward arena!")
      |> mes("Would you like to go there?")
      |> next()
      |> select(["Yes", "No."])

    case choice do
      1 ->
        ctx
        |> mes("[Teleporter]")
        |> mes("Let me guide you.")
        |> close2()
        |> warp("prt_are_in", 60, 14)

      2 ->
        ctx
        |> mes("[Teleporter]")
        |> mes("No problem, feel free to come back any time.")
        |> close()

      _ ->
        ctx
    end
  end
end
