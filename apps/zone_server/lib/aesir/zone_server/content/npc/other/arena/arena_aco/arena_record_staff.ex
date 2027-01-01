defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.ArenaRecordStaff do
  @moduledoc """
  Mathea, who keeps the Acolyte class Arena records.

  ## Behavior

  - Shows the top player and time of the Acolyte mode or of one of the four Priest level bands.
  - At startup, when no Acolyte record holder is stored, sets all five records to 8 minutes held
    by "Default".

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "arena_room",
        x: 94,
        y: 82,
        dir: 7,
        sprite: 79,
        name: "Arena Record Staff",
        scope: :shared,
        unique_name: "Arena Record Staff#aco"
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_event("OnInit", ctx) do
    if get_server_var(ctx, "arn_acotopn$", "") == "" do
      ctx
      |> set_server_var("arn_pritop60", 480)
      |> set_server_var("arn_pritop70", 480)
      |> set_server_var("arn_pritop80", 480)
      |> set_server_var("arn_pritop90", 480)
      |> set_server_var("arn_acotop", 480)
      |> set_server_var("arn_pritopn60$", "Default")
      |> set_server_var("arn_pritopn70$", "Default")
      |> set_server_var("arn_pritopn80$", "Default")
      |> set_server_var("arn_pritopn90$", "Default")
      |> set_server_var("arn_acotopn$", "Default")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx) do
    max_level = if Rathena.truthy?(checkre(ctx, 0)), do: "160", else: "99"

    {ctx, choice} =
      ctx
      |> mes("[Mathea]")
      |> mes("Hello, I'm in charge of")
      |> mes("the Acolyte Class Records")
      |> mes("in the Arena. If you'd like to")
      |> mes("view the other records, please")
      |> mes("talk to the Arena Record Staff,")
      |> mes("Owen Kheuv, and he'll help you.")
      |> next()
      |> mes("[Mathea]")
      |> mes("Would you like to")
      |> mes("see who are the top")
      |> mes("players in the Acolyte")
      |> mes("Class Arena Challenges?")
      |> mes("Please choose from the menu.")
      |> next()
      |> select([
        "Acolyte Mode",
        "Priest - Level 70 or lower",
        "Priest - Level 80 or lower",
        "Priest - Level 90 or lower",
        "Priest - Level 91 ~ #{max_level}"
      ])

    case choice do
      1 -> show_acolyte_record(ctx)
      2 -> show_priest_record(ctx, 60)
      3 -> show_priest_record(ctx, 70)
      4 -> show_priest_record(ctx, 80)
      5 -> show_priest_record(ctx, 90)
      _ -> ctx
    end
  end

  defp show_acolyte_record(ctx) do
    holder = get_server_var(ctx, "arn_acotopn$", "")
    {minutes, seconds} = record_time(ctx, "arn_acotop")

    ctx
    |> mes("[Mathea]")
    |> mes("^3131FF#{holder}^000000")
    |> mes("is the top player of the")
    |> mes("Acolyte Mode, finishing")
    |> mes("with a time of ^3131FF#{minutes}^000000 minutes")
    |> mes("and ^3131FF#{seconds}^000000 seconds. Thank you")
    |> mes("for participating in the Arena.")
    |> close()
  end

  defp show_priest_record(ctx, band) do
    holder = get_server_var(ctx, "arn_pritopn#{band}$", "")
    {minutes, seconds} = record_time(ctx, "arn_pritop#{band}")

    ctx
    |> mes("[Mathea]")
    |> mes("^3131FF#{holder}^000000")
    |> mes("is the top player of this")
    |> mes("Priest Mode, finishing ")
    |> mes("with a time of ^3131FF#{minutes} minutes")
    |> mes("and ^3131FF#{seconds} seconds. Thank you")
    |> mes("for participating in the Arena.")
    |> close()
  end

  defp record_time(ctx, time_var) do
    time = get_server_var(ctx, time_var, 0)
    {div(rem(time, 3600), 60), rem(time, 60)}
  end
end
