defmodule Aesir.ZoneServer.Content.Npc.Merchants.OldPharmacist.Pharmacist do
  @moduledoc """
  Old pharmacist who brews potions from herbs and empty bottles.

  ## Behavior

  - Turns away players who are carrying too much.
  - Brews Red, Orange, Yellow, White, Blue or Green Potions for herbs, one Empty Bottle and a
    zeny fee each, either as many as possible or a chosen amount of up to 100.
  - Explains the recipes. The listed Red Potion fee is 2 zeny, but 3 are charged.
  - For Orange Potions, "as many as I can" is counted from the Red Herbs when they are scarcer
    than the bottles, so it is refused if there are fewer Yellow Herbs than that.

  ## Credits

  - Original from rAthena, authors and Contributors
    - DZeroX
    - Lupus
    - L0ne_W0lf
    - Kisuka

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Fixed the fee for a chosen amount: `Zeny - (.@max*.@req_amount)` charged for the largest
    possible batch although `.@amount` potions were checked, consumed and given. It now charges
    for `.@amount`, as the Orange Potion branch does.
  - Fixed the Orange Potion funds check: `Zeny < .@max*3` and `Zeny < .@amount*3` did not cover
    the 5 zeny per potion that is announced and charged. Both now check 5 zeny.
  - A negative amount is refused like 0, the lowest value the original `input` can store.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "alberta_in", x: 16, y: 28, dir: 4, sprite: 61, name: "Pharmacist", scope: :shared}
    ]

  @red_herb 507
  @yellow_herb 508
  @white_herb 509
  @blue_herb 510
  @green_herb 511
  @empty_bottle 713

  @red_potion 501
  @orange_potion 502
  @yellow_potion 503
  @white_potion 504
  @blue_potion 505
  @green_potion 506

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes("- Wait a moment! -")
      |> mes("- Currently you're carrying -")
      |> mes("- too many items with you. -")
      |> mes("- Please come back later -")
      |> mes("- after you put some items into kafra storage. -")
      |> close()
    else
      main_menu(ctx)
    end
  end

  defp main_menu(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Old Pharmacist]")
      |> mes("Ummmm...")
      |> mes("What brings you here...?")
      |> next()
      |> select(["Make Potion", "Talk.", "Mixing Information", "Cancel"])

    case choice do
      1 -> offer_potions(ctx)
      2 -> reminisce(ctx)
      3 -> explain_recipes(ctx)
      4 -> scold_silence(ctx)
      _ -> ctx
    end
  end

  defp offer_potions(ctx) do
    if max_weight(ctx) - weight(ctx) < 5000 do
      ctx
      |> mes("[Old Pharmacist]")
      |> mes("Why are you carrying these so many!")
      |> mes("Don't be greedy, carry only as much you need!")
      |> next()
      |> mes("[Old Pharmacist]")
      |> mes("You are too heavy to receive potions from me...")
      |> mes("Go store some items in your storage first!")
      |> close()
    else
      choose_potion(ctx)
    end
  end

  defp choose_potion(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Old Pharmacist]")
      |> mes("You have all the stuff ready, right? Which one would you like?")
      |> next()
      |> select([
        "Red Potion.",
        "Orange Potion.",
        "Yellow Potion.",
        "White Potion.",
        "Blue Potion.",
        "Green Potion.",
        "Actually, I don't want anything."
      ])

    case choice do
      1 -> offer_brewing(ctx, @red_potion, [{@red_herb, 2}], 3)
      2 -> offer_brewing(ctx, @orange_potion, [{@red_herb, 1}, {@yellow_herb, 1}], 5)
      3 -> offer_brewing(ctx, @yellow_potion, [{@yellow_herb, 2}], 10)
      4 -> offer_brewing(ctx, @white_potion, [{@white_herb, 2}], 20)
      5 -> offer_brewing(ctx, @blue_potion, [{@blue_herb, 2}], 30)
      6 -> offer_brewing(ctx, @green_potion, [{@green_herb, 2}], 3)
      7 -> send_away(ctx)
      _ -> ctx
    end
  end

  defp offer_brewing(ctx, potion, herbs, fee) do
    ctx = mes(ctx, "[Old Pharmacist]")

    if has_materials?(ctx, herbs, 1) and zeny(ctx) >= 3 do
      choose_quantity(ctx, potion, herbs, fee)
    else
      ctx
      |> mes("You rascal! What did you expect?! Coming here with nothing. Tsk!")
      |> mes("Get lost!")
      |> close()
    end
  end

  defp choose_quantity(ctx, potion, herbs, fee) do
    batch = largest_batch(ctx, herbs)

    {ctx, choice} =
      ctx
      |> mes("How many?")
      |> next()
      |> select([
        "Make as many as I can.",
        "I want to choose an amount.",
        "Actually, I don't want anything."
      ])

    case choice do
      1 ->
        if can_brew?(ctx, herbs, fee, batch),
          do: brew(ctx, potion, herbs, fee, batch),
          else: refuse_missing_materials(ctx)

      2 ->
        ask_amount(ctx, potion, herbs, fee, batch)

      3 ->
        send_away(ctx)

      _ ->
        ctx
    end
  end

  defp ask_amount(ctx, potion, herbs, fee, batch) do
    {ctx, amount} =
      ctx
      |> mes("[Old Pharmacist]")
      |> mes(
        "Then pick a number below 100. If you don't want any, just enter '0'. With the materials you have, you can make about #{batch} potions."
      )
      |> next()
      |> input(:int)

    cond do
      amount <= 0 ->
        ctx
        |> mes("[Old Pharmacist]")
        |> mes("Make up your mind, will you?!")
        |> close()

      amount > 100 ->
        ctx
        |> mes("[Old Pharmacist]")
        |> mes("Are you deaf? I said less than 100!")
        |> close()

      can_brew?(ctx, herbs, fee, amount) ->
        ctx
        |> pause_before_brewing(potion)
        |> brew(potion, herbs, fee, amount)

      true ->
        refuse_missing_materials(ctx)
    end
  end

  defp pause_before_brewing(ctx, @orange_potion), do: next(ctx)
  defp pause_before_brewing(ctx, _potion), do: ctx

  defp brew(ctx, potion, herbs, fee, amount) do
    ctx = pay_zeny(ctx, amount * fee)

    herbs
    |> Enum.reduce(ctx, fn {herb, per_potion}, ctx -> delitem(ctx, herb, amount * per_potion) end)
    |> delitem(@empty_bottle, amount)
    |> give_item(potion, amount)
    |> mes("[Old Pharmacist]")
    |> mes(
      "Here you go. It's all done so you can take it. But remember! Abusing medicine is not good."
    )
    |> close()
  end

  defp can_brew?(ctx, herbs, fee, amount),
    do: has_materials?(ctx, herbs, amount) and zeny(ctx) >= amount * fee

  defp has_materials?(ctx, herbs, amount) do
    count_item(ctx, @empty_bottle) >= amount and
      Enum.all?(herbs, fn {herb, per_potion} -> count_item(ctx, herb) >= amount * per_potion end)
  end

  # The first herb scarcer than the bottles sets the batch, even if a later one is scarcer still.
  defp largest_batch(ctx, herbs) do
    bottles = count_item(ctx, @empty_bottle)

    herbs
    |> Enum.map(fn {herb, per_potion} -> div(count_item(ctx, herb), per_potion) end)
    |> Enum.find(bottles, &(&1 < bottles))
  end

  defp refuse_missing_materials(ctx) do
    ctx
    |> mes("[Old Pharmacist]")
    |> mes(
      "You rascal! You don't even have all the materials and you want me to make you potions?!"
    )
    |> close()
  end

  defp send_away(ctx) do
    ctx
    |> mes("[Old Pharmacist]")
    |> mes("What?!")
    |> mes("Grrr...")
    |> mes("Bleh!")
    |> mes("Get lost!")
    |> close()
  end

  defp reminisce(ctx) do
    ctx
    |> mes("[Old Pharmacist]")
    |> mes(
      "With medicine, you can increase a person's ability to regenerate. But, they're only good up to a point. *Sigh* I'm starting to think of the days when I was young. I must be getting old."
    )
    |> next()
    |> mes("[Old Pharmacist]")
    |> mes("Anyways, a potion is merely a potion. Nothing more and nothing less.")
    |> close()
  end

  defp explain_recipes(ctx) do
    ctx
    |> mes("[Old Pharmacist]")
    |> mes("Hrrrmm...")
    |> mes("You young ones can be quite annoying. But, since you asked, I'll explain.")
    |> next()
    |> mes("[Old Pharmacist]")
    |> mes(
      "Herbs work well by themselves, but if you use my special techniques and skills to make potions out of them, the effect is much much greater."
    )
    |> next()
    |> mes("[Old Pharmacist]")
    |> mes(
      "If you ask eagerly and politely, I will make them for you. But, not for free... Don't worry though, I only charge a small fee, so it's not that expensive."
    )
    |> next()
    |> mes("[Old Pharmacist]")
    |> mes("Red Potion - ^0098E52 Red Herbs, 1 Empty Bottle, 2 zeny fee.^000000")
    |> mes("Orange Potion - ^0098E51 Red Herb, 1 Yellow Herb, 1 Empty Bottle, 5 zeny fee.^000000")
    |> mes("Yellow Potion - ^0098E52 Yellow Herbs, 1 Empty Bottle, 10 zeny.^000000")
    |> next()
    |> mes("[Old Pharmacist]")
    |> mes("White Potion - ^0098E52 White Herbs, 1 Empty Bottle, 20 zeny fee.^000000")
    |> mes("Blue Potion - ^0098E52 Blue Herbs, 1 Empty Bottle, 30 zeny fee.^000000")
    |> mes("Green Potion - ^0098E52 Green Herbs, 1 Empty Bottle, 3 zeny fee.^000000")
    |> close()
  end

  defp scold_silence(ctx) do
    ctx
    |> mes("[Old Pharmacist]")
    |> mes("What a boring person. If you have something to say, why don't you say it?!")
    |> close()
  end
end
