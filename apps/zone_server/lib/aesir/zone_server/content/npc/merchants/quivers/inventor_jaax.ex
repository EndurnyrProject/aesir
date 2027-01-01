defmodule Aesir.ZoneServer.Content.Npc.Merchants.Quivers.InventorJaax do
  @moduledoc """
  Inventor who packs arrows into magic quivers.

  ## Behavior

  - Turns away players who are carrying too much.
  - Packs 500 arrows of one of twelve kinds into a quiver for 500 zeny, either one quiver or as
    many as the carried arrows fill.
  - The player must have more zeny than the price; the exact amount is refused.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Muad_Dib (Prometheus Project)
    - Dr.Evil
    - Nexon
    - Playtester
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon_in01",
        x: 5,
        y: 134,
        dir: 5,
        sprite: 89,
        name: "Inventor Jaax",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @arrows_per_quiver 500
  @quiver_price 500

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 or max_weight(ctx) - weight(ctx) < 2000 do
      ctx
      |> mes("[Inventor Jaax]")
      |> mes("Hey, you're carrying")
      |> mes(
        "way too much stuff. Why don't you stash it away in Kafra Storage? We can talk after you do that, right?"
      )
      |> close()
    else
      ctx
      |> present_invention()
      |> choose_quiver()
    end
  end

  defp present_invention(ctx) do
    ctx
    |> mes("[Inventor Jaax]")
    |> mes("My name is Jaax.")
    |> mes("Without ego, I can")
    |> mes("say that I am perhaps the")
    |> mes("^663300greatest inventor of our time^000000.")
    |> next()
    |> mes("[Inventor Jaax]")
    |> mes("This time, I've")
    |> mes("created something")
    |> mes(
      "truly extraordinary. I call them... ^663300Magic Quivers^000000 !! This will be remembered in history as an"
    )
    |> mes("arrow revolution!")
    |> emotion(:best)
    |> next()
    |> mes("[Inventor Jaax]")
    |> mes(
      "I've studied magic and quivers for years, working night and day until I finally figured how to condense arrows with magic! With magic quivers, you'll be carrying more arrows, but with less weight!"
    )
    |> next()
    |> mes("[Inventor Jaax]")
    |> mes(
      "Would you like to try using one of my arrow quivers? I have no doubt that someone like you can appreciate my genius!"
    )
    |> next()
  end

  defp choose_quiver(ctx) do
    {ctx, choice} =
      select(ctx, [
        "Quiver",
        "Iron Arrow Quiver",
        "Steel Arrow Quiver",
        "Oridecon Arrow Quiver",
        "Fire Arrow Quiver",
        "Silver Arrow Quiver",
        "Wind Arrow Quiver",
        "Stone Arrow Quiver",
        "Crystal Arrow Quiver",
        "Shadow Arrow Quiver",
        "Immaterial Arrow Quiver",
        "Rusty Arrow Quiver"
      ])

    case choice do
      1 -> offer_quiver(ctx, 1750, 12_004)
      2 -> offer_quiver(ctx, 1770, 12_005)
      3 -> offer_quiver(ctx, 1753, 12_006)
      4 -> offer_quiver(ctx, 1765, 12_007)
      5 -> offer_quiver(ctx, 1752, 12_008)
      6 -> offer_quiver(ctx, 1751, 12_009)
      7 -> offer_quiver(ctx, 1755, 12_010)
      8 -> offer_quiver(ctx, 1756, 12_011)
      9 -> offer_quiver(ctx, 1754, 12_012)
      10 -> offer_quiver(ctx, 1767, 12_013)
      11 -> offer_quiver(ctx, 1757, 12_014)
      12 -> offer_quiver(ctx, 1762, 12_015)
      _ -> ctx
    end
  end

  defp offer_quiver(ctx, arrow, quiver) do
    if count_item(ctx, arrow) >= @arrows_per_quiver,
      do: choose_quantity(ctx, arrow, quiver),
      else: explain_requirements(ctx)
  end

  defp choose_quantity(ctx, arrow, quiver) do
    {ctx, choice} =
      ctx
      |> mes("[Inventor Jaax]")
      |> mes("Excellent!")
      |> mes(
        "Are you carrying any Arrows with you? I'll provide you with a quiver that can carry #{@arrows_per_quiver} of your #{Rathena.getitemname(arrow)}s for only ^FF3131#{@quiver_price} Zeny^000000."
      )
      |> next()
      |> select(["Store as many Arrows in quivers as possible", "Purchase 1 quiver", "Cancel"])

    case choice do
      1 -> offer_all(ctx, arrow, quiver)
      2 -> buy_one(ctx, arrow, quiver)
      3 -> lament_refusal(ctx)
      _ -> ctx
    end
  end

  defp offer_all(ctx, arrow, quiver) do
    arrows = count_item(ctx, arrow)
    quivers = div(arrows, @arrows_per_quiver)
    price = quivers * @quiver_price

    {ctx, choice} =
      ctx
      |> mes("Number of")
      |> mes("Arrows: ^3131FF#{arrows} ^000000")
      |> mes("Maximum Number")
      |> mes("of Purchasable")
      |> mes("Quivers: ^3131FF#{quivers} ^000000")
      |> mes("Zeny required: ^3131FF#{price} Zeny^000000")
      |> next()
      |> mes("[Inventor Jaax]")
      |> mes("Would you like to")
      |> mes("buy as many Quivers")
      |> mes("as you can for the Arrows")
      |> mes("you are currently carrying?")
      |> next()
      |> select(["Yes", "Cancel"])

    cond do
      choice != 1 ->
        ctx
        |> mes("[Inventor Jaax]")
        |> mes("You changed your mind?")
        |> mes("When the glory of owning")
        |> mes("a quiver is so close?")
        |> close()

      zeny(ctx) > price ->
        sell(ctx, arrow, quiver, quivers)

      true ->
        ctx
        |> mes("[Inventor Jaax]")
        |> mes(
          "I'm sorry, but you don't have enough Zeny. I can't just give these away after working years"
        )
        |> mes("to develop this revolutionary technology!")
        |> close()
    end
  end

  defp buy_one(ctx, arrow, quiver) do
    if zeny(ctx) > @quiver_price do
      sell(ctx, arrow, quiver, 1)
    else
      ctx
      |> mes("[Inventor Jaax]")
      |> mes("You don't even")
      |> mes("have #{@quiver_price} Zeny?")
      |> mes("I'm so sorry. I had no")
      |> mes("idea that you were so...")
      |> mes("^333333Destitute^000000.")
      |> close()
    end
  end

  defp sell(ctx, arrow, quiver, quivers) do
    ctx
    |> mes("[Inventor Jaax]")
    |> mes("There you go!")
    |> mes(
      "Just remember, ^FF0000you won't be able to use the Quiver when your carried weight is 90% of your maximum weight limit^000000."
    )
    |> pay_zeny(quivers * @quiver_price)
    |> delitem(arrow, quivers * @arrows_per_quiver)
    |> give_item(quiver, quivers)
    |> next()
    |> mes("[Inventor Jaax]")
    |> mes("So...")
    |> mes("Just keep track")
    |> mes("of how much you're")
    |> mes("carrying from time")
    |> mes("to time and you should")
    |> mes("be alright.")
    |> close()
  end

  defp lament_refusal(ctx) do
    ctx
    |> mes("[Inventor Jaax]")
    |> mes("What...?")
    |> mes(
      "Do you not see that this invention can forever change the way Arrows are carried?! The future is now!"
    )
    |> close()
  end

  defp explain_requirements(ctx) do
    ctx
    |> mes("[Inventor Jaax]")
    |> mes(
      "You can carry a maximum of #{@arrows_per_quiver} Arrows within this quiver. It was made using my secret method,"
    )
    |> mes("so the total weight of the Arrows and Quiver is less than carrying the Arrows alone.")
    |> next()
    |> mes("[Inventor Jaax]")
    |> mes(
      "It's a miracle of science! One that you can experience for yourself if you bring me at least #{@arrows_per_quiver} Arrows and #{@quiver_price} Zeny for each Quiver."
    )
    |> close()
  end
end
