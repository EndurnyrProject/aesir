defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Toout do
  @moduledoc """
  Time limit of the Party Arena staging room.

  ## Behavior

  - After one minute, returns everyone in the room to the Arena lobby.
  - Ten seconds later, turns itself off and reopens the waiting room.
  - Is called off when a player enters the battle.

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
        y: 79,
        dir: 0,
        sprite: -1,
        name: "toout",
        scope: :shared,
        unique_name: "toout#party",
        trigger: {20, 20}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnInit", ctx)

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "toout#party")
  def on_event("OnTimer", ctx), do: initnpctimer(ctx)

  def on_event("OnTimer60000", ctx) do
    ctx |> set_server_var("arn_partywait", 0) |> enablenpc("toout#party")
  end

  def on_event("OnTimer70000", ctx) do
    ctx
    |> donpcevent("toout#party::OnStop")
    |> donpcevent("Ponox::OnStart")
    |> disablenpc("toout#party")
    |> send_to_lobby()
  end

  def on_event("OnTouch_", ctx), do: send_to_lobby(ctx)
  def on_event("OnEnter", ctx), do: enablenpc(ctx, "toout#party")
  def on_event("OnStop", ctx), do: stopnpctimer(ctx)

  # The timer has no player to warp, which ends the script there and leaves the area off.
  defp send_to_lobby(ctx) do
    ctx
    |> set_server_var("arn_partywait", 0)
    |> warp("arena_room", 100, 75)
    |> enablenpc("toout#party")
  end
end
