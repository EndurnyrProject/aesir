defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.HelperLonik do
  @moduledoc """
  Lonik reports whether the Party Arena battle room is occupied.

  ## Behavior

  - Advises waiting when someone is inside and encourages entering when the room is empty.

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
        x: 158,
        y: 82,
        dir: 1,
        sprite: 828,
        name: "Helper Lonik",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> emotion(:best)
      |> mes("[Lonik]")
      |> mes("Tah dah! Here I am!")
      |> next()
      |> mes("[Lonik]")
      |> mes("You are curious if there is anyone inside or not, aren't you?")
      |> next()
      |> mes("[Lonik]")
      |> mes("My answer is...")
      |> mes(".............")

    if Rathena.truthy?(getmapusers(ctx, "force_1-2")) do
      ctx
      |> emotion(:o)
      |> mes("Yes!")
      |> mes("There is someone inside.")
      |> next()
      |> mes("[Lonik]")
      |> mes("You'd better wait a little bit longer!")
      |> close()
    else
      ctx
      |> emotion(:x)
      |> mes("No!")
      |> mes("Go for it, good luck!")
      |> close()
    end
  end
end
