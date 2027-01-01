defmodule Aesir.ZoneServer.Content.Npc.Merchants.EnchanArm.ApprenticeCraftsman do
  @moduledoc """
  The Apprentice Craftsman, who adds a random stat enchantment to a body armor.

  ## Behavior

  - Explains the service to players who do not carry the 400,000 zeny fee.
  - Enchants an armor only when the player holds exactly one of it.
  - Takes the fee and the armor, then returns it with a random +1 to +3 stat, or not at all. The
    armor loses its refine level and cards. Slotted and high grade armors fail more often.

  ## Credits

  - Original from rAthena, authors and contributors:
    - L0ne_W0lf
    - Euphy
    - Daegaladh

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prontera",
        x: 165,
        y: 60,
        dir: 2,
        sprite: 73,
        name: "Apprentice Craftsman",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @fee 400_000

  @non_slotted_armors [2307, 2309, 2314, 2316, 2321, 2325, 2327, 2328, 2330, 2332, 2334] ++
                        [2335, 2341, 2344, 2346, 2348, 2350, 2337, 2386, 2394, 2395, 2396]

  @slotted_armors [2311, 2318, 2319, 2320, 2308, 2310, 2315, 2317, 2322, 2324] ++
                    [2326, 2331, 2333, 2336, 2342, 2345, 2347, 2349, 2351]

  @high_grade_armors [2364, 2365, 2391, 2374, 2375, 2376, 2377, 2378] ++
                       [2379, 2380, 2381, 2382, 2387, 2388, 2389, 2390]

  @impl true
  def on_talk(ctx) do
    ctx = ctx |> disable_items() |> mes("[Apprentice Craftsman]")

    if zeny(ctx) >= @fee do
      offer_enchantment(ctx)
    else
      ctx
      |> mes(
        "I am in charge of Enchanting Armors. Simply put, I've been studying ways to power-up armor."
      )
      |> next()
      |> mes("[Apprentice Craftsman]")
      |> mes(
        "If by any chance, you would want to enchant your armor, bring me 400,000 zeny and the armor you want to enchant and you are all set to go."
      )
      |> close()
    end
  end

  defp offer_enchantment(ctx) do
    {ctx, choice} =
      ctx
      |> mes("I've been studying ways to enhance an armor to maximize its capability.")
      |> next()
      |> mes("[Apprentice Craftsman]")
      |> mes(
        "Enchanting is an awesome skill that infuses a mysterious status powers into the armor's hidden socket."
      )
      |> next()
      |> mes("[Apprentice Craftsman]")
      |> mes(
        "However, you have to keep in mind that if there are two armors of the same kind in your possession, the Enchantment will be applied in the order they are placed in your inventory."
      )
      |> next()
      |> mes("[Apprentice Craftsman]")
      |> mes(
        "In that case, the Enchantment may be applied to an item which you didn't mean to Enchant. So just bring ^5555ffONE Armor^000000 you want enchanted to be safe..."
      )
      |> next()
      |> mes("[Apprentice Craftsman]")
      |> mes(
        "I'm not responsible for what would happen if you have more than one of the same kind in your inventory."
      )
      |> next()
      |> select(["Non Slotted Armor.", "Slotted Armor.", "High Grade Armor.", "Maybe next time."])

    case choice do
      1 ->
        choose_armor(ctx, @non_slotted_armors, "", 50)

      2 ->
        choose_armor(ctx, @slotted_armors, " [1]", 55)

      3 ->
        choose_armor(ctx, @high_grade_armors, "", 60)

      4 ->
        ctx
        |> mes("[Apprentice Craftsman]")
        |> mes("Please come back when you have any interest in enchanting your armor.")
        |> close()

      _ ->
        ctx
    end
  end

  defp choose_armor(ctx, armors, label_suffix, highest_roll) do
    {ctx, choice} = select(ctx, Enum.map(armors, &(Rathena.getitemname(&1) <> label_suffix)))
    armor = Enum.at(armors, choice - 1)
    ctx = mes(ctx, "[Apprentice Craftsman]")

    if count_item(ctx, armor) == 1 do
      confirm_enchantment(ctx, armor, highest_roll)
    else
      ctx
      |> mes("Hmm? There's nothing to be enchanted!")
      |> mes("Please come back with just ONE equipment to be enchanted.")
      |> close()
    end
  end

  defp confirm_enchantment(ctx, armor, highest_roll) do
    {ctx, choice} =
      ctx
      |> mes(
        "Socket enchant will cost you 400,000 zeny. And there will be a random option enchanted. Of course, there is a chance of breaking your armor."
      )
      |> next()
      |> mes("[Apprentice Craftsman]")
      |> mes("First and most importantly.")
      |> mes("^ff5555Existing Refine Level of the Armor")
      |> mes("and Cards will be GONE.^000000")
      |> mes("Do you still want to try an Enchant?")
      |> next()
      |> select(["Hmm... Let me think it over.", "Go ahead."])

    if choice == 1 do
      ctx
      |> mes("[Apprentice Craftsman]")
      |> mes("Well, I can't blame you. Safety first, eh?")
      |> mes("Now you have a nice day.")
      |> close()
    else
      ctx
      |> mes("[Apprentice Craftsman]")
      |> mes("Quite of an adventurer huh? Well, shall we?")
      |> close2()
      |> specialeffect2(:mappillar)
      |> enchant_armor(armor, highest_roll)
    end
  end

  defp enchant_armor(ctx, armor, highest_roll) do
    if zeny(ctx) < @fee do
      ctx
      |> mes("[Apprentice Craftsman]")
      |> mes("Sorry, but you don't have enough zeny.")
      |> close()
    else
      ctx
      |> progressbar("ffff00", 7)
      |> pay_zeny(@fee)
      |> delitem(armor, 1)
      |> return_armor(armor, enchantment(Enum.random(1..highest_roll)))
    end
  end

  defp return_armor(ctx, _armor, nil) do
    ctx
    |> specialeffect2(:pharmacy_fail)
    |> mes("[Apprentice Craftsman]")
    |> mes("Well that's too bad.")
    |> mes("The requested equipment has failed to enchant.")
    |> close()
  end

  defp return_armor(ctx, armor, enchantment),
    do: getitem2(ctx, armor, 1, 1, 0, 0, 0, 0, 0, enchantment)

  # Enchantment ids step by 10 per stat and end in the bonus minus one. A +3 takes one roll per
  # stat, a +2 two and a +1 three; higher rolls fail.
  defp enchantment(roll) when roll in 1..6, do: 4702 + 10 * (roll - 1)
  defp enchantment(roll) when roll in 7..18, do: 4701 + 10 * div(roll - 7, 2)
  defp enchantment(roll) when roll in 19..36, do: 4700 + 10 * div(roll - 19, 3)
  defp enchantment(_roll), do: nil
end
