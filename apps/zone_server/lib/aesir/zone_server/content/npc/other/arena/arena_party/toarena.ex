defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Toarena do
  @moduledoc """
  Way from the staging room into the Party Arena battle.

  ## Behavior

  - Opens once a player accepts the battle.
  - Charges 1,000 zeny, stops the staging time limit and moves the player to the battle map.
  - Returns players who cannot pay to the Arena lobby.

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
        y: 78,
        dir: 0,
        sprite: -1,
        name: "toarena",
        scope: :shared,
        unique_name: "toarena#party",
        trigger: {20, 20}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnInit", ctx)

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "toarena#party")

  def on_event("OnTouch_", ctx) do
    ctx =
      if zeny(ctx) < 1000 do
        warp(ctx, "arena_room", 100, 75)
      else
        ctx
        |> pay_zeny(1000)
        |> set_server_var("arn_partywait", 0)
        |> donpcevent("toout#party::OnStop")
        |> warp("force_1-2", 99, 26)
      end

    enablenpc(ctx, "toarena#party")
  end

  def on_event("OnEnter", ctx), do: enablenpc(ctx, "toarena#party")
end
