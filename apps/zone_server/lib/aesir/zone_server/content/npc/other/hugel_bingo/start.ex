defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.Start do
  @moduledoc """
  Manages the deadline for entering Bingo plates.

  ## Behavior

  - Starts the draws once all five plates are ready.
  - Cancels an incomplete round, clears the room and reopens the queue.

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
        x: 51,
        y: 51,
        dir: 0,
        sprite: 139,
        name: "start",
        scope: :shared,
        unique_name: "start#bingo"
      }
    ]

  alias Aesir.ZoneServer.EtsTable

  @impl true
  def on_talk(ctx), do: on_event("OnStart", ctx)

  @impl true
  def on_event("OnStart", ctx) do
    initnpctimer(ctx)
  end

  def on_event("OnEnter", ctx) do
    # The five players can finish their plates in separate processes at the same time.
    table = EtsTable.table_for(:server_temp_vars)
    ready = :ets.update_counter(table, "hu_bingoa", 1, {"hu_bingoa", 0})

    if ready == 5 do
      ctx |> donpcevent("start2#bingo::OnStart") |> stopnpctimer()
    else
      ctx
    end
  end

  def on_event("OnTimer1000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: Hello, everyone! I'm Eukran, your Bingo Guide~",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer6000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: Game participants, please enter the Warp Portal at the bottom of your screen and choose a Bingo Plate by entering a number.",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer11000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: All participants must choose their Bingo Plates within 3 minutes, or the game will be canceled.",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer192000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: Please enter a number in 5 seconds, or the game will be canceled.",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer200000", ctx) do
    mapannounce(
      ctx,
      "que_bingo",
      "Eukran: I'm sorry, but the game has been canceled. Please come again and enjoy a game of Bingo with us!",
      1,
      0xFFAB54
    )
  end

  def on_event("OnTimer202000", ctx) do
    ctx
    |> disablenpc("plate1#bingo")
    |> disablenpc("plate2#bingo")
    |> disablenpc("plate3#bingo")
    |> disablenpc("plate4#bingo")
    |> disablenpc("plate5#bingo")
  end

  def on_event("OnTimer203000", ctx) do
    ctx
    |> areawarp("que_bingo", 44, 115, 54, 126, "que_bingo", 40, 124)
    |> enablenpc("out3#bingo")
  end

  def on_event("OnTimer204000", ctx) do
    ctx
    |> areawarp("que_bingo", 44, 115, 54, 126, "que_bingo", 40, 121)
    |> disablenpc("out3#bingo")
    |> set_server_temp_var("hu_bingoa", 0)
    |> set_server_temp_var("hu_bingob", 0)
    |> donpcevent("Bingo Waiting Room::OnStart")
  end
end
