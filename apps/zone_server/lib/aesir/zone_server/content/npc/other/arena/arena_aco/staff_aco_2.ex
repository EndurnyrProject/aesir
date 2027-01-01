defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.StaffAco2 do
  @moduledoc """
  Staff member who records and rewards clears of the Acolyte class Arena stage.

  ## Behavior

  - Shows the clear time and the current record with its holder. Acolytes share one record; other
    jobs are ranked by base level: below 70, below 80, below 90, and 90 or more.
  - Gives 20 Arena Points for a clear, up to 30,000. Saves a time that ties or beats the record
    and has it announced in the Arena lobby.
  - Replaces a stored record below zero with the player's time and gives 50 points.
  - When the clear time is below zero, restores HP and SP and gives 20 points, or none when the
    balance is above 29,980. No record is saved.
  - Sends the player back to the lobby and reopens the waiting room. The stage is also reset,
    except after an invalid clear time.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  - Fixed the record announcements made while replacing an invalid record: the original fires
    `Vendigos::OnLineRec_aco` and `Vendigos::OnLineRec_pri`, which the lobby Vendigos does not
    define. It now fires `#Vendigos::OnLineRec_aco` and the `OnLineRec_pri60`, `70`, `80` or `90`
    of the same NPC, as the original does for an ordinary new record.
  - Fixed the record check: the original tests `gapaco`, a character variable that nothing sets,
    so every clear replaced the record. It now tests the difference the original computes in
    `.@gapaco`, as the four level stages and the party stage do with theirs.
  - Fixed the clear time: the stage stamps its start and end with `gettimetick(2)`, in Unix
    seconds, but the original splits them as HHMMSS, so 100 seconds counted as one minute and
    some runs came out negative. It is now the difference in seconds, the unit of the stored
    records, whose default of 480 is the stage's 8 minute limit.
  - Kept 20 points for an ordinary new record, although the staff promises more than for a clear.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_are_in",
        x: 25,
        y: 31,
        dir: 3,
        sprite: 67,
        name: "Staff",
        scope: :shared,
        unique_name: "Staff#aco-2"
      }
    ]

  @impl true
  def on_talk(ctx) do
    clear_time = get_server_temp_var(ctx, "arn_2", 0) - get_server_temp_var(ctx, "arn_1", 0)

    if clear_time < 0 do
      compensate_invalid_time(ctx)
    else
      review_clear(ctx, clear_time)
    end
  end

  defp compensate_invalid_time(ctx) do
    ctx =
      ctx
      |> emotion(:huk)
      |> mes("[Staff]")
      |> mes("How did you...?")
      |> mes("According to these re-")
      |> mes("Uh oh. These records")
      |> mes("got messed up somehow.")
      |> mes("Th-This isn't good at all!")
      |> mes("Now what am I gonna do?")
      |> next()
      |> mes("[Staff]")
      |> mes("Well, I'll give you the")
      |> mes("benefit of the doubt and")
      |> mes("assume you completed the")
      |> mes("arena battle under the time")
      |> mes("limit. So, let me give you the")
      |> mes("standard Arena Point reward.")
      |> next()
      |> mes("[Staff]")
      |> mes("I'm really sorry about")
      |> mes("this, especially if you")
      |> mes("broke some record, but")
      |> mes("all I can do is restore your")
      |> mes("HP and SP for you, #{char_name(ctx, 0)}.")
      |> percent_heal(hp: 100, sp: 100)
      |> next()
      |> mes("[Staff]")
      |> emotion(:flag)
      |> mes("Thank you.")
      |> mes("I hope you enjoy")
      |> mes("your time in the Arena~")
      |> close2()

    points = get_char_var(ctx, :arena_point, 0)
    ctx = if points > 29_980, do: ctx, else: set_char_var(ctx, :arena_point, points + 20)

    ctx
    |> warp("arena_room", 100, 75)
    |> donpcevent("#arn_timer_aco::OnStop")
    |> donpcevent("Acolyte Waiting Room::OnStart")
  end

  defp review_clear(ctx, clear_time) do
    name = char_name(ctx, 0)
    {time_var, holder_var, _event} = record_slot(ctx)
    record = get_server_var(ctx, time_var, 0)
    holder = get_server_var(ctx, holder_var, "")
    {minutes, seconds} = split_time(clear_time)
    {record_minutes, record_seconds} = split_time(record)

    ctx =
      ctx
      |> mes("[Staff]")
      |> mes("^3131FF#{name}^000000, right?")
      |> mes("Hey, you did great! You")
      |> mes("completed this Arena Battle")
      |> mes("in #{minutes} min and #{seconds} seconds!")
      |> next()
      |> mes("[Staff]")
      |> mes("Currently, ^3131FF#{holder}^000000")
      |> mes("is the top player, with a record")
      |> mes(
        "of ^3131FF#{record_minutes}^000000 minutes, ^3131FF#{record_seconds}^000000 seconds, of the Acolyte Class Time Force Battle."
      )
      |> next()

    cond do
      record < 0 -> replace_invalid_record(ctx, name, clear_time)
      record < clear_time -> reward_clear(ctx)
      true -> reward_record(ctx, name, clear_time)
    end
  end

  defp split_time(time), do: {div(rem(time, 3600), 60), rem(time, 60)}

  defp record_slot(ctx) do
    level = base_level(ctx)

    cond do
      base_job(ctx) == :acolyte -> {"arn_acotop", "arn_acotopn$", "#Vendigos::OnLineRec_aco"}
      level < 70 -> {"arn_pritop60", "arn_pritopn60$", "#Vendigos::OnLineRec_pri60"}
      level < 80 -> {"arn_pritop70", "arn_pritopn70$", "#Vendigos::OnLineRec_pri70"}
      level < 90 -> {"arn_pritop80", "arn_pritopn80$", "#Vendigos::OnLineRec_pri80"}
      true -> {"arn_pritop90", "arn_pritopn90$", "#Vendigos::OnLineRec_pri90"}
    end
  end

  defp replace_invalid_record(ctx, name, clear_time) do
    ctx
    |> emotion(:huk)
    |> mes("[Staff]")
    |> mes("Wait a second...")
    |> mes("Your time is better")
    |> mes("than that. Well now.")
    |> mes("It's time I made a little")
    |> mes("correction to the records.")
    |> next()
    |> emotion(:best)
    |> mes("[Staff]")
    |> mes("Wow! A new record!")
    |> mes("Excellent!")
    |> next()
    |> mes("[Staff]")
    |> mes("^333333*Ahem*^000000 Oh wow!")
    |> mes("A new record! Your")
    |> mes("name will now be listed")
    |> mes("under the Time Force Battle")
    |> mes("Arena - Acolyte Class Record!")
    |> save_record(name, clear_time)
    |> next()
    |> award_record_points(50)
    |> leave_and_reopen()
  end

  defp reward_record(ctx, name, clear_time) do
    ctx
    |> emotion(:huk)
    |> mes("[Staff]")
    |> mes("Wow! A new record!")
    |> mes("This is awsome!")
    |> next()
    |> mes("[Staff]")
    |> mes("Oooh... A brand new")
    |> mes("record. ^3131FF#{name}^000000, your")
    |> mes("name will now be listed in")
    |> mes("the Time Force Battle Arena")
    |> mes("Acolyte Class Records.")
    |> mes("Congratulations~")
    |> save_record(name, clear_time)
    |> next()
    |> award_record_points(20)
    |> leave_and_reopen()
  end

  defp save_record(ctx, name, clear_time) do
    {time_var, holder_var, event} = record_slot(ctx)

    ctx
    |> set_server_var(time_var, clear_time)
    |> set_server_var(holder_var, name)
    |> donpcevent(event)
  end

  defp award_record_points(ctx, points) do
    award_points(ctx, points, [
      "Let me reward you with some",
      "Arena Points. This time, you'll",
      "be getting more points since",
      "you set a new record. Please",
      "talk with ^3131FFVendigos^000000 in the lobby",
      "to check your new point total."
    ])
  end

  defp reward_clear(ctx) do
    ctx
    |> mes("[Staff]")
    |> mes("You didn't break the")
    |> mes("current record this time,")
    |> mes("but you still gave an awesome")
    |> mes("performance. Excellent work!")
    |> next()
    |> award_points(20, [
      "Let me reward you",
      "with some Arena Points.",
      "Please check your new",
      "Arena Point total in the",
      "Arena Lobby by speaking",
      "to the friendly ^3131FFVendigos.^000000"
    ])
    |> leave_and_reopen()
  end

  defp award_points(ctx, points, reward_lines) do
    if get_char_var(ctx, :arena_point, 0) == 30_000 do
      refuse_points(ctx)
    else
      ctx =
        reward_lines
        |> Enum.reduce(mes(ctx, "[Staff]"), &mes(&2, &1))
        |> next()
        |> mes("[Staff]")
        |> mes("Well, I hope you")
        |> mes("enjoyed your battle.")
        |> mes("Now let me guide you")
        |> mes("back to the Arena Lobby...")
        |> close2()

      balance = get_char_var(ctx, :arena_point, 0)
      set_char_var(ctx, :arena_point, min(balance + points, 30_000))
    end
  end

  defp refuse_points(ctx) do
    ctx
    |> mes("[Staff]")
    |> mes("Alright, let me reward you")
    |> mes("with some Arena Poi--Wait.")
    |> mes("I can't. Your Arena Points are")
    |> mes("already maxed out. I'm sorry,")
    |> mes("but you'll have to spend some before you can receive more points.")
    |> next()
    |> mes("[Staff]")
    |> mes("Anyway, you can check")
    |> mes("your current Arena Point")
    |> mes("total in the Arena Lobby")
    |> mes("with Vendigos. Well, I hope")
    |> mes("you enjoyed your battle. Now, let me guide you back outside...")
    |> close2()
  end

  defp leave_and_reopen(ctx) do
    ctx
    |> specialeffect2(:exit)
    |> warp("arena_room", 100, 75)
    |> donpcevent("#arn_timer_aco::OnStop")
    |> donpcevent("allkill#aco::OnEnable")
    |> donpcevent("Acolyte Waiting Room::OnStart")
  end
end
