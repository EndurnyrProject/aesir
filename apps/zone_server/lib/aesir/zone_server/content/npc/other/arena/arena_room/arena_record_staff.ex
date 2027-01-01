defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.ArenaRecordStaff do
  @moduledoc """
  Owen Kheuv, who keeps the Izlude Arena records.

  ## Behavior

  - Shows the top player or party of the chosen stage and its record time.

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
        y: 82,
        dir: 5,
        sprite: 57,
        name: "Arena Record Staff",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Owen Kheuv]")
      |> mes("Hello, my name is Own Kheuv")
      |> mes("in charge of every arena stage record of players.")
      |> next()
      |> mes("[Owen Kheuv]")
      |> mes("Would you like to check the top record players in each stage?")
      |> mes("If so, please choose a menu below.")
      |> next()
      |> select(["Lv 50 Stage", "Lv 60 Stage", "Lv 70 Stage", "Lv 80 Stage", "Party Stage"])

    case choice do
      1 -> show_record(ctx, "Currently the top player of the arena Lv 50 stage is ^3131FF ", "50")
      2 -> show_record(ctx, "Currenly the top player of the arena Lv 60 stage is ^3131FF", "60")
      3 -> show_record(ctx, "Currenly the top player of the arena Lv 70 stage is ^3131FF", "70")
      4 -> show_record(ctx, "Currenly the top player of the arena Lv 80 stage is ^3131FF", "80")
      5 -> show_record(ctx, "Currenly the top party is ^3131FF", "pt")
      _ -> ctx
    end
  end

  defp show_record(ctx, intro, stage) do
    holder = get_server_var(ctx, "arena_#{stage}topn$", "")
    minutes = get_server_var(ctx, "top_#{stage}min", 0)
    seconds = get_server_var(ctx, "top_#{stage}sec", 0)

    ctx
    |> mes("[Owen Kheuv]")
    |> mes(
      "#{intro}#{holder}^000000, the top record is ^3131FF#{minutes}^000000 minutes ^3131FF#{seconds}^000000 seconds."
    )
    |> close()
  end
end
