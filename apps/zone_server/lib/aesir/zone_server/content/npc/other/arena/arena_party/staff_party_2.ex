defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.StaffParty2 do
  @moduledoc """
  Staff member who records and rewards clears of the Party Arena stage.

  ## Behavior

  - Shows the clear time and the current record with the party that holds it.
  - Gives 40 Arena Points for a clear, or 100 for a time that ties or beats the record.
  - Gives no points when the balance is already above 29,980, or 29,900 for a record.
  - Lets the party leader save a record under a party name, which is announced in the Arena
    lobby. A leader who wants to think it over can come back, and is not rewarded until then.
  - Sends the player back to the lobby. The leader's departure also resets the stage and
    reopens its waiting room.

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
  - Fixed the effect shown after a clear without a record: the original misspells `EF_HIT5`
    as `EH_HIT5`, which is not an effect. The script's other staff exits use `EF_HIT5`.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_are_in",
        x: 77,
        y: 135,
        dir: 3,
        sprite: 67,
        name: "Staff",
        scope: :shared,
        unique_name: "Staff#party-2"
      }
    ]

  @impl true
  def on_talk(ctx) do
    name = char_name(ctx, 0)
    {minutes, seconds} = clear_time(ctx)

    gap =
      60 * get_server_var(ctx, "top_ptmin", 0) + get_server_var(ctx, "top_ptsec", 0) -
        (60 * minutes + seconds)

    ctx =
      ctx
      |> set_temp_var(:record_minpt, minutes)
      |> set_temp_var(:record_secpt, seconds)
      |> set_temp_var(:gappt, gap)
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
      reward_record(ctx, minutes, seconds)
    end
  end

  # The stage stamps only the minute and second of each end, so a run can cross the hour.
  defp clear_time(ctx) do
    start_minute = get_server_var(ctx, "arena_minptst", 0)
    start_second = get_server_var(ctx, "arena_secptst", 0)
    end_minute = get_server_var(ctx, "arena_minptend", 0)
    end_second = get_server_var(ctx, "arena_secptend", 0)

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
        "The fastest party among people who cleared party arena time force battle is ^3131FF#{get_server_var(ctx, "arena_pttopn$", "")}^000000."
      )
      |> next()

    holder = get_server_var(ctx, "arena_pttopn$", "")
    minutes = get_server_var(ctx, "top_ptmin", 0)
    seconds = get_server_var(ctx, "top_ptsec", 0)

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
        award_points(ctx, 40)
      end

    ctx
    |> reopen_for_leader()
    |> specialeffect2(:hit5)
    |> donpcevent("cast#pt::OnNomal1")
    |> warp("arena_room", 100, 75)
  end

  defp reward_record(ctx, minutes, seconds) do
    ctx =
      ctx
      |> emotion(:huk)
      |> mes("[Staff]")
      |> mes("Wow! You have renewed the record!")
      |> mes("What a great job!")
      |> next()

    if party_leader?(ctx) == 1 do
      offer_registration(ctx, minutes, seconds)
    else
      pay_record(ctx)
    end
  end

  defp offer_registration(ctx, minutes, seconds) do
    {ctx, choice} =
      ctx
      |> mes("[Staff]")
      |> mes(
        "You can record you and your party members on ^FF0000the hall of Arena Time Force Battle party ^000000."
      )
      |> mes(
        "When you enter a name, the name will be remained on the top unless someone make a new record."
      )
      |> next()
      |> mes("[Staff]")
      |> mes(
        "Please enter a name within 10 letters which can represent you and your party members."
      )
      |> next()
      |> select(["Ok.", "Let me think."])

    case choice do
      1 -> register_party(ctx, minutes, seconds)
      2 -> postpone_registration(ctx)
      _ -> ctx
    end
  end

  defp register_party(ctx, minutes, seconds) do
    {ctx, party_name} = input(ctx, :string)

    {ctx, choice} =
      ctx
      |> mes("[Staff]")
      |> mes("You have entered ^3131FF#{party_name}^000000. Is it correct?")
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 ->
        ctx
        |> set_server_var("top_ptmin", minutes)
        |> set_server_var("top_ptsec", seconds)
        |> set_server_var("arena_pttopn$", party_name)
        |> donpcevent("Vendigos::OnLineRec_pt")
        |> mes("[Staff]")
        |> mes("Your record has been entered.")
        |> next()
        |> pay_record()

      2 ->
        postpone_registration(ctx)

      _ ->
        ctx
    end
  end

  defp postpone_registration(ctx) do
    ctx
    |> mes("[Staff]")
    |> mes("Please take your time and think up a nice name.")
    |> close()
  end

  defp pay_record(ctx) do
    ctx =
      if get_char_var(ctx, :arena_point, 0) > 29_900 do
        refuse_points(ctx)
      else
        ctx
        |> mes("[Staff]")
        |> mes("Let me reward you with some arena points.")
        |> mes(
          "At the same time, since you have renewed the record you will receive an extra amount of the points this time."
        )
        |> next()
        |> award_points(100)
      end

    ctx
    |> reopen_for_leader()
    |> specialeffect2(:hit5)
    |> warp("arena_room", 100, 75)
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

  defp reopen_for_leader(ctx) do
    if party_leader?(ctx) == 1 do
      ctx
      |> donpcevent("#arn_timer_pt::OnStop")
      |> donpcevent("alloff#pt::OnEnable")
      |> donpcevent("Ponox::OnStart")
    else
      ctx
    end
  end
end
