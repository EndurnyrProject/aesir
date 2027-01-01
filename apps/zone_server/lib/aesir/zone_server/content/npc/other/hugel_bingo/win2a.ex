defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.Win2a do
  @moduledoc """
  Awards Marvelous Medals to the Bingo winner.

  ## Behavior

  - Awards 50 medals for a win on draw 16 and one on any later draw.
  - Announces the winner and starts the exit sequence.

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
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "win2a",
        scope: :shared,
        unique_name: "win2a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "win2b",
        scope: :shared,
        unique_name: "win2b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "win2c",
        scope: :shared,
        unique_name: "win2c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "win2d",
        scope: :shared,
        unique_name: "win2d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "win2e",
        scope: :shared,
        unique_name: "win2e#bingo",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    Enum.reduce(~w(a b c d e), ctx, fn seat, ctx -> disablenpc(ctx, "win2#{seat}#bingo") end)
  end

  def on_event("OnTouch", ctx) do
    if winner(ctx) == char_name(ctx, 0) do
      ctx
      |> specialeffect(:sui_explosion)
      |> soundeffect("tming_success.wav", 1)
      |> give_item(7515, medals(ctx))
      |> initnpctimer()
    else
      ctx
    end
  end

  def on_event("OnTimer1000", ctx), do: announce(ctx, "Wow, Bingo! It's Bingo!")
  def on_event("OnTimer5000", ctx), do: announce(ctx, "#{winner(ctx)} has said Bingo!")

  def on_event("OnTimer10000", ctx) do
    prize = if medals(ctx) == 50, do: "50 Marvelous Medals", else: "1 Marvelous Medal"
    announce(ctx, "Congratulations, #{winner(ctx)}! You will be rewarded with #{prize}.")
  end

  def on_event("OnTimer15000", ctx) do
    announce(ctx, "Thank you all for participating in the game. See you next time!")
  end

  def on_event("OnTimer20000", ctx) do
    ctx |> donpcevent("end#bingo::OnEnd") |> donpcevent("win2a#bingo::OnInit")
  end

  defp winner(ctx), do: get_server_temp_var(ctx, "bingowinner$", "")
  defp medals(ctx), do: if(get_server_temp_var(ctx, "bingoresult", 0) == 16, do: 50, else: 1)
  defp announce(ctx, text), do: mapannounce(ctx, "que_bingo", "Eukran: #{text}", 1, 0xFFAB54)
end
