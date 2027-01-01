defmodule Aesir.ZoneServer.Content.Npc.Merchants.AdvancedRefiner.Suhnbi do
  @moduledoc """
  Armsmith who refines worn equipment with enriched ores for a better success rate.

  ## Behavior

  - Offers the equipment the player is wearing and refuses anything that cannot be refined or is
    already at +10.
  - Asks for one enriched ore and a service fee, and warns the player when the attempt can break
    the item.
  - Takes the ore and the fee, then checks that the item, its refine level and its cards are still
    the ones that were offered. A swapped item ends the deal without a refund.
  - Raises the refine level on success and destroys the item on failure.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Zephyrus
    - Yommy
    - Euphy
    - Secret

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/advanced_refiner.txt
  - LLM-assisted Elixir refactor
  - The VIP price surcharge is left out because `VIP_SCRIPT` is 0 in the original build
  - The original joined the equipment menu into one string and split it on `:`, so an item such as
    "Circulation of Life: Spring" became two options and every later option picked the wrong slot.
    Each worn item is now a single option.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon",
        x: 157,
        y: 146,
        dir: 6,
        sprite: 85,
        name: "Suhnbi",
        scope: :shared,
        unique_name: "Suhnbi#cash"
      },
      %{
        map: "moc_para01",
        x: 26,
        y: 185,
        dir: 4,
        sprite: 85,
        name: "Suhnmi",
        scope: :renewal,
        unique_name: "Suhnmi#eden"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FIsequipcardhack
  alias Aesir.ZoneServer.Content.Npc.Functions.FIsequipidhack
  alias Aesir.ZoneServer.Content.Npc.Functions.FIsequiprefinehack
  alias Aesir.ZoneServer.Script.Rathena

  # Equip indices in menu order: top headgear, armor, left hand, right hand, garment, shoes,
  # both accessories, middle headgear, low headgear.
  @worn_slots [6, 7, 8, 9, 3, 2, 0, 1, 5, 4]
  @max_refine 10
  @type_selector 2
  @armor_type 4
  @weapon_type 5

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> disable_items()
      |> mes("[Suhnbi]")
      |> mes("I am the Armsmith")
      |> mes("I can refine all kinds of weapons,")
      |> mes("armor and equipment, so let me")
      |> mes("know what you want to refine.")
      |> next()

    if Enum.any?(@worn_slots, &worn?(ctx, &1)) do
      {ctx, choice} = select(ctx, Enum.map(@worn_slots, &slot_label(ctx, &1)))
      inspect_equipment(ctx, Enum.at(@worn_slots, choice - 1))
    else
      ctx
      |> mes("[Suhnbi]")
      |> mes("I don't think I can refine any items you have...")
      |> close()
    end
  end

  defp worn?(ctx, slot), do: getequipisequiped(ctx, slot) == 1

  defp slot_label(ctx, slot) do
    if worn?(ctx, slot),
      do: "#{equip_position_name(ctx, slot)}-[#{getequipname(ctx, slot)}]",
      else: ""
  end

  defp inspect_equipment(ctx, slot) do
    cond do
      not worn?(ctx, slot) ->
        close(ctx)

      getequipisenableref(ctx, slot) == 0 ->
        ctx
        |> mes("[Suhnbi]")
        |> mes("Go find another Blacksmith. You can't refine this thing.")
        |> close()

      getequiprefinerycnt(ctx, slot) >= @max_refine ->
        ctx
        |> mes("[Suhnbi]")
        |> mes("Hmm... someone perfected this already. I don't think I can work on it further.")
        |> close()

      true ->
        quote_refine(ctx, appraise(ctx, slot))
    end
  end

  defp appraise(ctx, slot) do
    item_id = getequipid(ctx, slot)

    %{
      slot: slot,
      item_id: item_id,
      type: getiteminfo(ctx, item_id, @type_selector),
      refine: getequiprefinerycnt(ctx, slot),
      cards: Enum.map(0..3, &getequipcardid(ctx, slot, &1)),
      ore: getequiprefinecost(ctx, slot, :enriched, :material_id),
      price: getequiprefinecost(ctx, slot, :enriched, :zeny_cost)
    }
  end

  defp quote_refine(ctx, %{type: type} = item) when type in [@armor_type, @weapon_type] do
    {ctx, choice} =
      ctx
      |> mes("[Suhnbi]")
      |> mention_weapon_level(item)
      |> mes(
        "To refine that, you'll need to have one ^ff9999#{Rathena.getitemname(item.ore)}^000000 and #{item.price} zeny."
      )
      |> mes("Would you like to continue?")
      |> next()
      |> select(["Yes", "No"])

    cond do
      choice != 1 ->
        ctx
        |> mes("[Suhnbi]")
        |> mes("I can't help it even if you're not happy about it...")
        |> close()

      getequippercentrefinery(ctx, item.slot) < 100 ->
        warn_of_breakage(ctx, item)

      true ->
        take_payment(ctx, item)
    end
  end

  defp quote_refine(ctx, _item), do: close(ctx)

  defp mention_weapon_level(ctx, %{type: @weapon_type, slot: slot}),
    do: mes(ctx, "You want to refine a level #{getequipweaponlv(ctx, slot)} weapon?")

  defp mention_weapon_level(ctx, _armor), do: ctx

  defp warn_of_breakage(ctx, %{type: @weapon_type} = item) do
    {ctx, choice} =
      ctx
      |> mes("[Suhnbi]")
      |> mes("Wow!!")
      |> mes("This weapon probably")
      |> mes("looks like it's been refined...")
      |> mes("many times...")
      |> mes("It may break if")
      |> mes("you refine it again.")
      |> next()
      |> mes("And if it breaks,")
      |> mes("you can't use it anymore!")
      |> mes("All the cards in it and the properties ^ff0000will be lost^000000!")
      |> mes("^ff0000Besides, the equipment will break!^000000")
      |> mes("Are you sure you still want to continue?")
      |> next()
      |> select(["Yes", "No"])

    if choice == 2 do
      ctx
      |> mes("[Suhnbi]")
      |> mes("Good.")
      |> mes(
        "Because if the weapon breaks from unreasonable refining, then I get a bad mood, too."
      )
      |> close()
    else
      take_payment(ctx, item)
    end
  end

  defp warn_of_breakage(ctx, armor) do
    {ctx, choice} =
      ctx
      |> mes("[Suhnbi]")
      |> mes("Giggle. Giggle. Oh, you have guts, daring to refine this.")
      |> mes("You know it's pretty risky, don't you?")
      |> next()
      |> mes("If your defensive equipment is broken, you'll never be able to use it again.")
      |> mes("Even your cards and your modifications will ^ff0000completely disappear^000000.")
      |> mes("Do you really wish to continue?")
      |> next()
      |> select(["Yes", "No"])

    if choice == 2 do
      ctx
      |> mes("[Suhnbi]")
      |> mes("What nonsense. You waste my precious time.")
      |> mes("Get lost, punk.")
      |> close()
    else
      take_payment(ctx, armor)
    end
  end

  defp take_payment(ctx, item) do
    if count_item(ctx, item.ore) > 0 and zeny(ctx) > item.price do
      {ctx, swapped?} =
        ctx
        |> delitem(item.ore, 1)
        |> pay_zeny(item.price)
        |> check_swap(item)

      if swapped?, do: expose_swap(ctx), else: attempt_refine(ctx, item)
    else
      ctx
      |> mes("[Suhnbi]")
      |> mes("Are these all you have?")
      |> mes(
        "I'm very sorry, but I can't do anything without all the materials. Besides, I deserve some payments for my work, don't I?"
      )
      |> close()
    end
  end

  # Every check runs even after a mismatch, because each one logs its own.
  defp check_swap(ctx, item) do
    {ctx, other_item} = FIsequipidhack.call(ctx, [item.slot, item.item_id])
    {ctx, other_refine} = FIsequiprefinehack.call(ctx, [item.slot, item.refine])
    {ctx, other_cards} = FIsequipcardhack.call(ctx, [item.slot | item.cards])

    {ctx, 1 in [other_item, other_refine, other_cards]}
  end

  defp expose_swap(ctx) do
    ctx
    |> mes("[Suhnbi]")
    |> emotion(:fret)
    |> mes("Wait a second...")
    |> mes("Do you think I'm stupid?!")
    |> mes("You switched the item while I wasn't looking! Get out of here!")
    |> close()
  end

  defp attempt_refine(ctx, item) do
    ctx = ctx |> mes("[Suhnbi]") |> mes("Clang! Clang! Clang!")

    if getequippercentrefinery(ctx, item.slot, 1) > Enum.random(0..99),
      do: finish_refine(ctx, item),
      else: break_equipment(ctx, item)
  end

  defp finish_refine(ctx, item) do
    kind = if item.type == @weapon_type, do: "weapon", else: "armor"

    ctx
    |> successrefitem(item.slot)
    |> next()
    |> emotion(:best)
    |> mes("[Suhnbi]")
    |> mes("There you go! It's done.")
    |> mes(
      "It's been a while since I've made such a fine #{kind}. You must be happy because it has become stronger!"
    )
    |> close()
  end

  defp break_equipment(ctx, item) do
    ctx
    |> failedrefitem(item.slot)
    |> next()
    |> emotion(if Enum.random(0..4) == 0, do: :money, else: :huk)
    |> mes("[Suhnbi]")
    |> mes("Uuuuuuuuuummmmmph!!!")
    |> next()
    |> mes("[Suhnbi]")
    |> mes("...")
    |> mes(".....")
    |> mes(".......Huhuhuhuhu~")
    |> mes("........It was your choice and my ability, no regret.")
    |> close()
  end
end
