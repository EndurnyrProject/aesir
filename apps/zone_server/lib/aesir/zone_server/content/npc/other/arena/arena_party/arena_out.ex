defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.ArenaOut do
  @moduledoc """
  Way out of the Party Arena staging room.

  ## Behavior

  - Frees the Helper for the next player and returns whoever steps on it to the Arena lobby.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Inkfish
    - L0ne_w0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_party.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_are_in",
        x: 73,
        y: 74,
        dir: 0,
        sprite: -1,
        name: "arena_out",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx |> set_server_var("arn_partywait", 0) |> warp("arena_room", 100, 75)
  end
end
