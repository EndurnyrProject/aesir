defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaPoint.ArenaPointManager do
  @moduledoc """
  Checks balances and converts Turbo Track Points into Arena Points.

  ## Behavior

  - Offers fixed trades or up to twenty lots of ten Track Points at once.
  - The six-point option grants two Arena Points despite the menu saying three.
  - Bulk trades reject a resulting balance of 29,000 or more. Fixed trades use
    the starting balance limits for their respective menu options.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_point.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_are_in",
        x: 103,
        y: 11,
        dir: 3,
        sprite: 732,
        name: "Arena Point Manager",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Arena Point Manager]")
      |> mes("I hope you're having a good")
      |> mes("time in the Arena. If you've")
      |> mes("earned Turbo Track Points at")
      |> mes("Al De Baran's Turbo Track, I can,")
      |> mes("convert them into Arena Points.")
      |> next()
      |> select(["Point Check", "Convert Points", "^660000Conversion Info^000000"])

    case choice do
      1 -> ctx |> balance() |> close()
      2 -> ctx |> balance() |> next() |> conversions()
      3 -> close(ctx)
      _ -> ctx
    end
  end

  defp balance(ctx) do
    ctx
    |> mes("[Arena Point Manager]")
    |> mes("#{char_name(ctx, 0)},")
    |> mes("you currently have")
    |> mes("#{get_char_var(ctx, :arena_point, 0)} Arena Points")
    |> mes("and #{get_char_var(ctx, :tt_point, 0)} Turbo Track Points.")
  end

  defp conversions(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Arena Point Manager]")
      |> mes("Please choose from among")
      |> mes("the Track Point to Arena Point")
      |> mes("conversions. Keep in mind that")
      |> mes("when you convert more than 10")
      |> mes("Track Points at one time, you can only convert in ^4D4DFFmultiples of 10^000000.")
      |> next()
      |> select([
        "2 TP -> 1 AP",
        "4 TP -> 2 AP",
        "6 TP -> 3 AP",
        "8 TP -> 4 AP",
        "10 TP and more",
        "Cancel"
      ])

    case choice do
      1 -> fixed_trade(ctx, 28_999, 2, 1)
      2 -> fixed_trade(ctx, 28_998, 4, 2)
      3 -> fixed_trade(ctx, 28_997, 6, 2)
      4 -> fixed_trade(ctx, 28_996, 8, 4)
      5 -> bulk_trade(ctx)
      6 -> cancel(ctx)
      _ -> ctx
    end
  end

  defp fixed_trade(ctx, limit, cost, reward) do
    cond do
      get_char_var(ctx, :arena_point, 0) > limit ->
        over_limit(ctx)

      get_char_var(ctx, :tt_point, 0) < cost ->
        ctx
        |> mes("[Arena Point Manager]")
        |> mes("I'm sorry, but you don't have")
        |> mes("enough Turbo Track Points.")
        |> mes("You need at least 2 Turbo Track Points for this conversion service.")
        |> close()

      true ->
        ctx
        |> mes("[Arena Point Manager]")
        |> mes("#{char_name(ctx, 0)},")
        |> mes("you've converted #{cost} Track")
        |> mes("Points into #{reward} Arena Point.")
        |> exchange(cost, reward)
    end
  end

  defp bulk_trade(ctx) do
    {ctx, lots} =
      ctx
      |> mes("[Arena Point Manager]")
      |> mes("Please enter the number")
      |> mes("of times you wish to convert")
      |> mes("10 Turbo Track Points into")
      |> mes("Arena Points. The largest")
      |> mes("value you may enter is 20.")
      |> mes("To cancel, enter ''^3355FF0^000000.''")
      |> next()
      |> input(:int)

    cost = 10 * lots
    reward = 5 * lots

    cond do
      lots <= 0 ->
        cancel(ctx)

      lots > 20 ->
        ctx
        |> mes("[Arena Point Manager]")
        |> mes("Your request exceeds")
        |> mes("the maximum limit. Please")
        |> mes("enter a value no greater than 20.")
        |> close()

      get_char_var(ctx, :arena_point, 0) + reward > 28_999 ->
        over_limit(ctx)

      get_char_var(ctx, :tt_point, 0) < cost ->
        ctx
        |> mes("[Arena Point Manager]")
        |> mes("I'm sorry, but")
        |> mes("you don't have enough")
        |> mes("Turbo Track Points to")
        |> mes("perform this Arena")
        |> mes("Point conversion.")
        |> close()

      true ->
        ctx
        |> mes("[Arena Point Manager]")
        |> mes("You have converted")
        |> mes("10 Turbo Track Points")
        |> mes("into 5 Arena Points #{lots} times.")
        |> mes("A total of #{cost} Turbo Track Points were converted into")
        |> mes("#{reward} Arena Points.")
        |> exchange(cost, reward)
    end
  end

  defp exchange(ctx, cost, reward) do
    ctx =
      ctx
      |> set_char_var(:tt_point, get_char_var(ctx, :tt_point, 0) - cost)
      |> set_char_var(:arena_point, get_char_var(ctx, :arena_point, 0) + reward)
      |> next()

    ctx
    |> mes("[Arena Point Manager]")
    |> mes("#{char_name(ctx, 0)},")
    |> mes("you now have")
    |> mes("^4682B4#{get_char_var(ctx, :arena_point, 0)}^000000 Arena Points")
    |> mes("and ^00688B#{get_char_var(ctx, :tt_point, 0)}^000000 Turbo Track Points.")
    |> mes("Thank you for your patronage.")
    |> close()
  end

  defp cancel(ctx) do
    ctx
    |> mes("[Arena Point Manager]")
    |> mes("You have")
    |> mes("canceled")
    |> mes("this service.")
    |> close()
  end

  defp over_limit(ctx) do
    ctx
    |> mes("[Arena Point Manager]")
    |> mes("You will exceed the")
    |> mes("maximum amount of")
    |> mes("Arena Points if we proceed")
    |> mes("with this conversion of your")
    |> mes("Turbo Track Points. You cannot")
    |> mes("have more than 29,000 Arena Points.")
    |> next()
    |> mes("[Arena Point Manager]")
    |> mes("Please spend some of")
    |> mes("your Arena Points before")
    |> mes("using this service again.")
    |> mes("Thank you for your patronage.")
    |> close()
  end
end
