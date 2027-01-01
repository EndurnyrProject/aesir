defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.LiveBroadcast do
  @moduledoc """
  Tells a GM how many players are in each Izlude Arena map.

  ## Behavior

  - Requires GM level 99.
  - Lists the player count of every level stage, the party stage and the waiting room.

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
        x: 76,
        y: 176,
        dir: 5,
        sprite: 802,
        name: "Live Broadcast",
        scope: :shared,
        unique_name: "Live Broadcast#arena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FGmNpc.call(ctx, [])

    ctx
    |> mes("[Live Broadcast]")
    |> report_users("force_1-1", "Lv 50s map")
    |> report_users("force_2-1", "Lv 60s map")
    |> report_users("force_3-1", "Lv 70s map")
    |> report_users("force_4-1", "Lv 80s map")
    |> report_users("force_1-2", "party map")
    |> report_users("arena_room", "the waiting room")
    |> close()
  end

  defp report_users(ctx, map, place) do
    mes(ctx, "Currently there are #{getmapusers(ctx, map)} people in #{place}.")
  end
end
