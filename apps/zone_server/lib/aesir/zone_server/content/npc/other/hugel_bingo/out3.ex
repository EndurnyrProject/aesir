defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.Out3 do
  @moduledoc """
  Returns stragglers to the lobby when board selection times out.

  ## Credits

  - Original from rAthena by SinSloth
  - Contributors: Yommy, Samuray22, Kisuka and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/hugel_bingo.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "que_bingo",
        x: 50,
        y: 138,
        dir: 1,
        sprite: 139,
        name: "out3",
        scope: :shared,
        unique_name: "out3#bingo",
        trigger: {5, 8}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnInit", ctx)

  @impl true
  def on_event("OnInit", ctx) do
    disablenpc(ctx, "out3#bingo")
  end

  def on_event("OnTouch_", ctx) do
    warp(ctx, "que_bingo", 40, 121)
  end
end
