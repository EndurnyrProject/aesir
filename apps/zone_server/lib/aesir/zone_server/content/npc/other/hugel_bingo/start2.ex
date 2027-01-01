defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.Start2 do
  @moduledoc """
  Runs the timed Bingo draw.

  ## Behavior

  - Shuffles the numbers 1 through 25 and alternates calls with clearing the plates.
  - Returns everyone to the lobby if time runs out without a winner.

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
        x: 52,
        y: 52,
        dir: 0,
        sprite: 139,
        name: "start2",
        scope: :shared,
        unique_name: "start2#bingo"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FuncBingoresult

  @impl true
  def on_talk(ctx), do: on_event("OnStop", ctx)

  @impl true
  def on_event("OnStop", ctx) do
    stopnpctimer(ctx)
  end

  def on_event("OnStart", ctx) do
    initnpctimer(ctx)
  end

  def on_event("OnTimer2000", ctx) do
    ctx
    |> mapannounce("que_bingo", "Eukran: Great, everyone seems to be ready~", 1, 0xFFAB54)
    |> disablenpc("plate1#bingo")
    |> disablenpc("plate2#bingo")
    |> disablenpc("plate3#bingo")
    |> disablenpc("plate4#bingo")
    |> disablenpc("plate5#bingo")
  end

  def on_event("OnTimer5000", ctx) do
    ctx
    |> mapannounce("que_bingo", "Eukran: Now, let the game begin!", 1, 0xFFAB54)
    |> set_server_var("bingo", Enum.shuffle(1..25))
  end

  def on_event("OnTimer8000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: I'll announce the Bingo Numbers. If you get 5 lines by matching 5 Bingo Numbers in a straight line on your Bingo Plate, yell out ''Bingo'' to win~",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer10000", ctx), do: draw(ctx, 1)
  def on_event("OnTimer15000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer25000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer35000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer45000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer55000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer65000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer75000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer85000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer95000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer105000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer115000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer125000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer135000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer145000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer155000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer179000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer199000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer219000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer239000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer259000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer279000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer299000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer319000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer339000", ctx), do: donpcevent(ctx, "1a#bingo::OnInit")
  def on_event("OnTimer20000", ctx), do: draw(ctx, 2)
  def on_event("OnTimer30000", ctx), do: draw(ctx, 3)
  def on_event("OnTimer40000", ctx), do: draw(ctx, 4)
  def on_event("OnTimer50000", ctx), do: draw(ctx, 5)
  def on_event("OnTimer60000", ctx), do: draw(ctx, 6)
  def on_event("OnTimer70000", ctx), do: draw(ctx, 7)
  def on_event("OnTimer80000", ctx), do: draw(ctx, 8)
  def on_event("OnTimer90000", ctx), do: draw(ctx, 9)
  def on_event("OnTimer100000", ctx), do: draw(ctx, 10)
  def on_event("OnTimer110000", ctx), do: draw(ctx, 11)
  def on_event("OnTimer120000", ctx), do: draw(ctx, 12)
  def on_event("OnTimer130000", ctx), do: draw(ctx, 13)
  def on_event("OnTimer140000", ctx), do: draw(ctx, 14)
  def on_event("OnTimer150000", ctx), do: draw(ctx, 15)
  def on_event("OnTimer160000", ctx), do: draw(ctx, 16)
  def on_event("OnTimer180000", ctx), do: draw(ctx, 17)
  def on_event("OnTimer200000", ctx), do: draw(ctx, 18)
  def on_event("OnTimer220000", ctx), do: draw(ctx, 19)
  def on_event("OnTimer240000", ctx), do: draw(ctx, 20)
  def on_event("OnTimer260000", ctx), do: draw(ctx, 21)
  def on_event("OnTimer280000", ctx), do: draw(ctx, 22)
  def on_event("OnTimer300000", ctx), do: draw(ctx, 23)
  def on_event("OnTimer320000", ctx), do: draw(ctx, 24)
  def on_event("OnTimer340000", ctx), do: draw(ctx, 25)

  def on_event("OnTimer440000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: I've announced all of the selected numbers, but I haven't heard anyone yell ''Bingo.''",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer445000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: I'll give you all 10 seconds to check if any of you have won. If no one can yell ''Bingo'' in 10 seconds, this game will end without a winner.",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer460000", ctx) do
    ctx
    |> mapannounce(
      "que_bingo",
      "Eukran: I'm sorry, but this game has ended without a winner. Thanks for playing, everyone~",
      1,
      0xFFAB54
    )
    |> donpcevent("1a#bingo::OnInit")
    |> areawarp("que_bingo", 44, 115, 54, 126, "que_bingo", 40, 121)
    |> set_server_temp_var("hu_bingoa", 0)
    |> donpcevent("Bingo Waiting Room::OnStart")
  end

  defp draw(ctx, number) do
    {ctx, _} = FuncBingoresult.call(ctx, [number])
    ctx
  end
end
