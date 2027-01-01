defmodule Aesir.ZoneServer.Content.Npc.Merchants.HairDyer.HairDyer do
  @moduledoc """
  Rossa, the hair dyer of the Lighthalzen beauty salon.

  ## Behavior

  - Dyes hair in one of eight colors for 1,000 zeny and one matching Dyestuffs item.
  - Asks for a different color when the player already wears the chosen one, at no cost.
  - Offers another color after each dye, and ends the visit when the player is satisfied, keeps
    their color, or lacks the Dyestuffs or the fee.
  - Explains the price, then returns to the menu.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Lupus
    - Samuray22
    - JohnnyPlayy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Fixed declining a color: the original `case 9` set `.@choose_success` to 2 to end the visit, but
    still ran the color check below it with `.@headpalette` unset. A player with dyed hair who
    answered "I like my hair color." paid 1,000 zeny and lost the dye, and any other player got
    the "no need to dye it the same color" page after the window closed. Declining now ends the
    visit after Rossa's farewell.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "lhz_in02",
        x: 100,
        y: 134,
        dir: 3,
        sprite: 850,
        name: "Hair Dyer",
        scope: :shared,
        unique_name: "Hair Dyer#lich"
      }
    ]

  @fee 1000

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Rossa]")
    |> greet()
    |> offer_services()
  end

  defp greet(ctx) do
    if sex(ctx) == 1 do
      ctx
      |> mes("Welcome, come in~")
      |> mes("Oh, I see that you take")
      |> mes("much better care of your")
      |> mes("hair than those other boys.")
      |> mes("Now would you like to dye")
      |> mes("your hair another color?")
    else
      ctx
      |> mes("Oh, wow~ Where did")
      |> mes("you get your hair styled?")
      |> mes("I love it! But... It would")
      |> mes("be even more beautiful if")
      |> mes("you dyed your hair. What")
      |> mes("do you think about that?")
    end
  end

  defp offer_services(ctx) do
    {ctx, choice} =
      ctx
      |> next()
      |> select(["Dye Hair", "Coloring Information", "Cancel"])

    case choice do
      1 -> present_colors(ctx)
      2 -> ctx |> explain_dyeing() |> offer_services()
      3 -> say_goodbye(ctx)
      _ -> ctx
    end
  end

  defp present_colors(ctx) do
    ctx
    |> mes("[Rossa]")
    |> mes("Ho ho ho ho~")
    |> mes("So which color would")
    |> mes("you like to try? Something")
    |> mes("vivid or dark? Sexy or cute?")
    |> next()
    |> choose_color(:first_dye)
  end

  defp explain_dyeing(ctx) do
    ctx
    |> mes("[Rossa]")
    |> mes("When you're feeling")
    |> mes("down, when you just want")
    |> mes("to look nice for the one you")
    |> mes("love, or when you just want")
    |> mes("a different look, why don't")
    |> mes("you dye your hair?")
    |> next()
    |> mes("[Rossa]")
    |> mes("All you need is one")
    |> mes("Dyestuffs item of the")
    |> mes("color that you want to")
    |> mes("dye your hair, as well as")
    |> mes("a 1,000 zeny service fee.")
    |> mes("I'm here for your beauty needs~")
  end

  defp say_goodbye(ctx) do
    ctx
    |> mes("[Rossa]")
    |> mes("You know, when you")
    |> mes("put some effort into")
    |> mes("your appearance, you'll")
    |> mes("not only look better, but")
    |> mes("you'll feel better about")
    |> mes("yourself. Makes sense, right?")
    |> close()
  end

  defp choose_color(ctx, stage) do
    {ctx, choice} =
      select(ctx, [
        "Red, please.",
        "Yellow, please.",
        "Purple, please.",
        "Orange, please.",
        "Green, please.",
        "Blue, please.",
        "White, please.",
        "Dark Brown, please.",
        "I like my hair color."
      ])

    case choice do
      color when color in 1..8 -> dye_hair(ctx, dye(color), stage)
      9 -> keep_color(ctx, stage)
      _ -> ctx
    end
  end

  # Menu choice to {hair palette, Dyestuffs item, end of the "you didn't bring" refusal}.
  defp dye(1), do: {8, 975, ["Scarlet Dyestuffs with you..."]}
  defp dye(2), do: {1, 976, ["Lemon Dyestuffs with you..."]}
  defp dye(3), do: {2, 981, ["Violet Dyestuffs with you..."]}
  defp dye(4), do: {3, 980, ["Orange Dyestuffs with you..."]}

  defp dye(5),
    do: {4, 979, ["Darkgreen Dyestuffs", "with you. Would you come", "back after you get some?"]}

  defp dye(6),
    do: {5, 978, ["Cobaltblue Dyestuffs", "with you. Would you come", "back after you get some?"]}

  defp dye(7), do: {6, 982, ["White Dyestuffs with you..."]}
  defp dye(8), do: {7, 983, ["Black Dyestuffs with you..."]}

  defp dye_hair(ctx, {palette, dyestuffs, missing_dyestuffs}, stage) do
    cond do
      getlook(ctx, 6) == palette ->
        ctx
        |> mes("[Rossa]")
        |> mes("Hmm, your hair color")
        |> mes("is still fine, so there's")
        |> mes("no need to dye it the same")
        |> mes("color again, if that's what")
        |> mes("you're worried about.")
        |> next()
        |> choose_color(stage)

      count_item(ctx, dyestuffs) == 0 ->
        ctx
        |> mes("[Rossa]")
        |> mes("Oh, I'm sorry dear,")
        |> mes("but I can't dye your")
        |> mes("hair if you didn't bring")
        |> then(&Enum.reduce(missing_dyestuffs, &1, fn line, ctx -> mes(ctx, line) end))
        |> end_visit()

      zeny(ctx) < @fee ->
        ctx
        |> mes("[Rossa]")
        |> mes("Oh, I'm so sorry dear,")
        |> mes("but my service fee is")
        |> mes("1,000 zeny. Did you forget")
        |> mes("to bring your money with you?")
        |> end_visit()

      true ->
        ctx
        |> delitem(dyestuffs, 1)
        |> pay_zeny(@fee)
        |> setlook(6, palette)
        |> offer_another_color()
    end
  end

  defp offer_another_color(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Rossa]")
      |> mes("Ooh, I like this color!")
      |> mes("But would you like to")
      |> mes("try a different one?")
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 ->
        ctx
        |> mes("[Rossa]")
        |> mes("Please select")
        |> mes("another color~")
        |> next()
        |> choose_color(:another_dye)

      2 ->
        ctx
        |> mes("[Rossa]")
        |> mes("An excellent choice~")
        |> mes("Alright then, thank you")
        |> mes("for using my service and")
        |> mes("I hope you come by again!")
        |> end_visit()

      _ ->
        ctx
    end
  end

  defp keep_color(ctx, :first_dye) do
    ctx
    |> mes("[Rossa]")
    |> mes("Oh, I see. Still, I can't")
    |> mes("help but feel so disappointed.")
    |> mes("You'd look so good if you dyed")
    |> mes("your hair a different color~")
    |> end_visit()
  end

  defp keep_color(ctx, :another_dye) do
    ctx
    |> mes("[Rossa]")
    |> mes("Are you sure?")
    |> mes("Alright then, you")
    |> mes("know what's best for")
    |> mes("your beauty and to tell")
    |> mes("the truth, I agree with you~")
    |> end_visit()
  end

  defp end_visit(ctx), do: ctx |> close2() |> close()
end
