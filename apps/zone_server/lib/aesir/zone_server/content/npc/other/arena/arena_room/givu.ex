defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.Givu do
  @moduledoc """
  Runs the Arena point exchange and souvenir photo service.

  ## Behavior

  - Checks carrying capacity before offering items, experience, photos or a balance inquiry.
  - Trades 40 points for base experience according to the player's level and game mode.
  - Charges 10 points on photo confirmation and starts the chosen subject's timed poses.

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
        map: "prt_are_in",
        x: 98,
        y: 14,
        dir: 3,
        sprite: 728,
        name: "Givu",
        scope: :shared,
        unique_name: "Givu#arena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FuncAreRew

  @rewards [
    {"Honey", [518, 5, 20]},
    {"Royal Jelly", [526, 5, 30]},
    {"Mastela Fruit", [522, 5, 30]},
    {"Condensed White Potion", [547, 8, 30]},
    {"Anodyne", [605, 3, 20]},
    {"Yggdrasil Seed", [608, 1, 20]},
    {"Yggdrasilberry", [607, 1, 40]},
    {"Old Blue Box", [603, 1, 100]},
    {"Old Purple Box", [617, 1, 300]},
    {"Old Card Album", [616, 1, 1000]}
  ]

  @subjects [
    {"Baphomet", 1039},
    {"Dark Lord", 1272},
    {"Doppelganger", 1046},
    {"Eddga", 1115},
    {"Dracula", 1389},
    {"Samurai", 1492},
    {"Stormy Knight", 1251},
    {"Phreeoni", 1159},
    {"Girl", 6969},
    {"Valkyrie", 7777}
  ]

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{526, 5}]) == 0 do
      ctx
      |> mes("- Wait a moment! -")
      |> mes("- Currently you're carrying -")
      |> mes("- too many items with you. -")
      |> mes("- Please lighten your weight -")
      |> mes("- and try again. -")
      |> close()
    else
      services(ctx)
    end
  end

  defp services(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Givu]")
      |> mes("Hello, there. Welcome to the world of Arena.")
      |> mes("My name is Givu, I am in charge of arena point exchange program.")
      |> next()
      |> mes("[Givu]")
      |> mes("You can exchange your arena points with various stuffs.")
      |> mes("Please choose a menu below.")
      |> next()
      |> select([
        "Exchange with Consumable items",
        "Exchange with EXP points",
        "Take a Souvenir Picture",
        "Check Current Arena Points"
      ])

    case choice do
      1 -> consumables(ctx)
      2 -> experience(ctx)
      3 -> photos(ctx)
      4 -> balance(ctx)
      _ -> ctx
    end
  end

  defp consumables(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Givu]")
      |> mes("What consumable item do you wish to exchange?")
      |> next()
      |> select(Enum.map(@rewards, &elem(&1, 0)))

    case Enum.at(@rewards, choice - 1) do
      {_, bundle} -> FuncAreRew.call(ctx, bundle)
      nil -> ctx
    end
  end

  defp experience(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Givu]")
      |> mes("Would you like to exchange your arena points with experience points?")
      |> mes("It requires 40 arena points.")
      |> next()
      |> select(["Cancel", "Yes"])

    case choice do
      1 -> finish(ctx, "You have canceled your request.")
      2 -> exchange_exp(ctx)
      _ -> ctx
    end
  end

  defp exchange_exp(ctx) do
    points = get_char_var(ctx, :arena_point, 0)

    if points < 40 do
      insufficient_points(ctx)
    else
      ctx = set_char_var(ctx, :arena_point, points - 40)
      multiplier = if checkre(ctx, 3) == 1, do: 1, else: 10

      ctx
      |> getexp(exp_reward(base_level(ctx)) * multiplier, 0)
      |> finish("You have gained experience points. Thank you.")
    end
  end

  defp exp_reward(level) when level < 70, do: 300
  defp exp_reward(level) when level < 80, do: 900
  defp exp_reward(level) when level < 90, do: 1000
  defp exp_reward(_level), do: 3000

  defp photos(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Givu]")
      |> mes("You have chosen a souvenir picture services.")
      |> next()
      |> select(["About souvenir Picture Services", "Take a picture"])

    case choice do
      1 ->
        ctx
        |> mes("[Givu]")
        |> mes("Do you see stairs at the right side of me?")
        |> next()
        |> mes("[Givu]")
        |> mes("At the stairs, you can take a screenshot with an NPC or a monster.")
        |> next()
        |> mes("[Givu]")
        |> mes(
          "When you choose an NPC or a monster, it will show some emotion icons ^FF0000for 1 minute^000000."
        )
        |> next()
        |> finish("Don't miss the chance to take a picture with your favorite NPC!")

      2 ->
        if get_server_temp_var(ctx, "arena_picture", 0) == 0 do
          choose_subject(ctx)
        else
          finish(ctx, "A souvenir picture services is on progress. Please wait.")
        end

      _ ->
        ctx
    end
  end

  defp choose_subject(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Givu]")
      |> mes("Please choose an NPC at below.")
      |> mes("The NPC will appear for 1 minute and this service requires 10 arena points.")
      |> next()
      |> select(Enum.map(@subjects, &elem(&1, 0)))

    case Enum.at(@subjects, choice - 1) do
      {_, id} -> ctx |> set_server_temp_var("arena_picture_id", id) |> confirm_photo()
      nil -> ctx
    end
  end

  defp confirm_photo(ctx) do
    if get_char_var(ctx, :arena_point, 0) < 10 do
      insufficient_points(ctx)
    else
      {ctx, choice} =
        ctx
        |> mes("[Givu]")
        |> mes("Would you like to take a picture with #{subject_name(ctx)}?")
        |> next()
        |> select(["Yes", "No"])

      case choice do
        1 -> start_photo(ctx)
        2 -> finish(ctx, "Would you like to consider a little longer?")
        _ -> ctx
      end
    end
  end

  defp subject_name(ctx) do
    case get_server_temp_var(ctx, "arena_picture_id", 0) do
      6969 -> "pretty girls"
      7777 -> "a Valkyrie"
      id -> "a #{getmonsterinfo(ctx, id, 1)}"
    end
  end

  defp start_photo(ctx) do
    ctx =
      ctx
      |> set_char_var(:arena_point, get_char_var(ctx, :arena_point, 0) - 10)
      |> set_server_temp_var("arena_picture", 1)

    id = get_server_temp_var(ctx, "arena_picture_id", 0)
    subject = "#arena_#{id}"
    ctx = ctx |> enablenpc(subject) |> movenpc(subject, 96, 28)

    ctx =
      if id == 6969 do
        ctx |> enablenpc("#arena_ss_2") |> enablenpc("#arena_ss_3") |> enablenpc("#arena_ss_4")
      else
        ctx
      end

    ctx |> donpcevent("npctime#arena::OnStart") |> finish("Thank you.")
  end

  defp balance(ctx) do
    ctx =
      ctx
      |> mes("[Givu]")
      |> mes("Let me check #{char_name(ctx, 0)}'s current arena points.")
      |> next()

    finish(
      ctx,
      "#{char_name(ctx, 0)} has total ^3131FF#{get_char_var(ctx, :arena_point, 0)}^000000 points."
    )
  end

  defp insufficient_points(ctx) do
    ctx
    |> mes("[Givu]")
    |> mes("You do not have enough arena points.")
    |> mes("Please check the total amount of arena points you have.")
    |> close()
  end

  defp finish(ctx, message), do: ctx |> mes("[Givu]") |> mes(message) |> close()
end
