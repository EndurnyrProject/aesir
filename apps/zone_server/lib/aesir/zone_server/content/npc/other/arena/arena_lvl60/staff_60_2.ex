defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Staff602 do
  @moduledoc """
  Staff member who records and rewards clears of the level 60 solo Arena stage.

  ## Behavior

  - Shows the clear time and the current record with its holder.
  - Gives 20 Arena Points for a clear, or 50 for a time that ties or beats the record.
  - Gives no points when the balance is already above 29,980, or 29,950 for a record.
  - Saves a new record and has it announced in the Arena lobby.
  - Sends the player back to the lobby, then resets the stage and reopens its waiting room.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_are_in",
        x: 25,
        y: 135,
        dir: 3,
        sprite: 67,
        name: "Staff",
        scope: :shared,
        unique_name: "Staff#60-2"
      }
    ]

  @impl true
  def on_talk(ctx) do
    name = char_name(ctx, 0)
    {minutes, seconds} = clear_time(ctx)

    gap =
      60 * get_server_var(ctx, "top_60min", 0) + get_server_var(ctx, "top_60sec", 0) -
        (60 * minutes + seconds)

    ctx =
      ctx
      |> set_temp_var(:record_min60, minutes)
      |> set_temp_var(:record_sec60, seconds)
      |> set_temp_var(:gap60, gap)
      |> mes("[Staff]")
      |> mes("Wow, you did a good job~ ")
      |> mes("Your name is...^3131FF#{name}^000000, isn't it?")
      |> mes("^3131FF#{name}^000000, total time you spent to pass the battle..")
      |> next()
      |> mes("[Staff]")
      |> mes("is #{minutes}minutes #{seconds}seconds.")
      |> mes("Congratulations!")
      |> next()
      |> show_record()

    if gap < 0 do
      reward_clear(ctx)
    else
      reward_record(ctx, name, minutes, seconds)
    end
  end

  # The stage stamps only the minute and second of each end, so a run can cross the hour.
  defp clear_time(ctx) do
    start_minute = get_server_var(ctx, "arena_min60st", 0)
    start_second = get_server_var(ctx, "arena_sec60st", 0)
    end_minute = get_server_var(ctx, "arena_min60end", 0)
    end_second = get_server_var(ctx, "arena_sec60end", 0)

    minutes =
      if end_minute < start_minute,
        do: 60 - start_minute + end_minute,
        else: end_minute - start_minute

    if end_second < start_second,
      do: {minutes - 1, 60 - start_second + end_second},
      else: {minutes, end_second - start_second}
  end

  defp show_record(ctx) do
    ctx =
      ctx
      |> mes("[Staff]")
      |> mes(
        "The fastest player among people who cleared Lv60 arena time force battle is ^3131FF#{get_server_var(ctx, "arena_60topn$", "")}^000000."
      )
      |> next()

    holder = get_server_var(ctx, "arena_60topn$", "")
    minutes = get_server_var(ctx, "top_60min", 0)
    seconds = get_server_var(ctx, "top_60sec", 0)

    ctx
    |> mes("[Staff]")
    |> mes(
      "^3131FF#{holder}^000000's running time was ^3131FF#{minutes}^000000minutes ^3131FF#{seconds}^000000seconds."
    )
    |> next()
  end

  defp reward_clear(ctx) do
    ctx =
      ctx
      |> mes("[Staff]")
      |> mes("Although you failed to make a new record, I hope you will succeed next time.")
      |> next()

    ctx =
      if get_char_var(ctx, :arena_point, 0) > 29_980 do
        refuse_points(ctx)
      else
        award_points(ctx, 20)
      end

    ctx
    |> specialeffect2(:exit)
    |> donpcevent("cast#60::OnNomal1")
    |> leave_and_reopen()
  end

  defp reward_record(ctx, name, minutes, seconds) do
    ctx =
      ctx
      |> emotion(:huk)
      |> mes("[Staff]")
      |> mes("Wow! You have renewed the record!")
      |> mes("What a great job!")
      |> next()
      |> mes("[Staff]")
      |> mes(
        "You have been recorded as the fastest player among people who cleared ^FF0000Arena Time Force Battle lvl 60s^000000, ^3131FF#{name}^000000."
      )
      |> set_server_var("top_60min", minutes)
      |> set_server_var("top_60sec", seconds)
      |> set_server_var("arena_60topn$", name)
      |> donpcevent("Vendigos::OnLineRec_60")
      |> next()

    ctx =
      if get_char_var(ctx, :arena_point, 0) > 29_950 do
        refuse_points(ctx)
      else
        ctx
        |> mes("[Staff]")
        |> mes("Let me reward you with some arena points.")
        |> mes(
          "At the same time, since you have renewed the record you will receive an extra amount of the points this time."
        )
        |> next()
        |> award_points(50)
      end

    ctx
    |> specialeffect2(:hit5)
    |> donpcevent("cast#60::OnNomal2")
    |> leave_and_reopen()
  end

  defp refuse_points(ctx) do
    ctx
    |> mes("[Staff]")
    |> mes("Then let me reward you with some arena points....eh?")
    |> mes(
      "Your arena points have exceeded the maximum amount. I cannot give you more points until you spend some points."
    )
    |> next()
    |> mes("[Staff]")
    |> mes("You can check the amount of arena points you have in the arena waiting room.")
    |> next()
    |> mes("[Staff]")
    |> mes("I hope you had a good time and let me guide you to the entrance of arena.")
    |> mes("Thank you.")
    |> close2()
  end

  defp award_points(ctx, points) do
    ctx
    |> set_char_var(:arena_point, get_char_var(ctx, :arena_point, 0) + points)
    |> mes("[Staff]")
    |> mes("Let me reward you some arena points.")
    |> mes(
      "If you wish to check the amount of arena points you have, please go talk to ^3131FFVendigos^000000 at the arena entrance."
    )
    |> next()
    |> mes("[Staff]")
    |> mes("Let me guide you to the entrance of arena.")
    |> mes("See you later~")
    |> close2()
  end

  defp leave_and_reopen(ctx) do
    ctx
    |> warp("arena_room", 100, 75)
    |> donpcevent("#arn_timer_60::OnStop")
    |> donpcevent("alloff#60::OnEnable")
    |> donpcevent("Lv60 Waiting Room::OnStart")
  end
end
