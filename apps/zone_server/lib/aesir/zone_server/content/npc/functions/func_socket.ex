defmodule Aesir.ZoneServer.Content.Npc.Functions.FuncSocket do
  @moduledoc """
  Seiyablem's slot addition attempt on one piece of equipment.

  ## Behavior

  - Names the materials and the zeny fee, then warns what a failure destroys. Weapons and armor get
    different warnings.
  - An accepted attempt needs the fee, every material and the equipment; otherwise nothing is taken.
  - A roll from 1 to 100 strictly between the two bounds succeeds and gives the slotted version.
    The equipment, the materials and the fee are consumed on success and on failure.
  - S Class attempts are recognised by their upper bound and succeed with their own visual effect.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Dev Team
    - Lupus
    - Toms
    - Evera
    - SinSloth
    - ultramage
    - L0ne_W0lf
    - Samuray22
    - Kisuka
    - Gepard
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/socket_enchant.txt
  - LLM-assisted Elixir refactor
  - The transpiler read the right-hand equip location constant `EQP_HAND_R` as an unset character
    variable, so every weapon got the armor warning. It is the location bit again.
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Rathena

  @item_locations 5
  @right_hand 2
  @steel 999
  @s_class_roll_below 51

  @doc """
  Callable rAthena global function `Func_Socket(item, slotted_item, roll_above, roll_below, fee,
  material, amount[, material, amount])`, with `fee` in thousands of zeny; throws
  `{:script_end, ctx}` when the dialog closes.
  """
  @spec call(Ctx.t(), [integer()]) :: no_return()
  def call(ctx, [item, slotted_item, roll_above, roll_below, fee | materials]) do
    offer = %{
      item: item,
      slotted_item: slotted_item,
      roll_above: roll_above,
      roll_below: roll_below,
      fee: fee,
      materials: Enum.chunk_every(materials, 2)
    }

    {ctx, choice} =
      ctx
      |> disable_items()
      |> mes("[Seiyablem]")
      |> requirements(offer)
      |> next()
      |> mes("[Seiyablem]")
      |> warning(weapon?(ctx, item))
      |> mes("Do you still want to try to add a Slot?")
      |> next()
      |> select(["Attempt Slot Addition", "Cancel"])

    throw({:script_end, answer(ctx, choice, offer)})
  end

  defp requirements(ctx, offer) do
    name = Rathena.getitemname(offer.item)
    [material | extra] = Enum.map(offer.materials, &quantity/1)

    ctx
    |> mes("You want to add a Slot to a #{name}?")
    |> mes(
      "Alright, please bring me #{material}, #{Enum.map_join(extra, &"#{&1} ")}and my ^FF0000#{thousands(offer.fee)},000 zeny^000000 service fee."
    )
    |> mes("Ah, and don't forget to bring that #{name}!")
  end

  defp quantity([item, amount]) do
    plural = if amount > 1 and item != @steel, do: "s", else: ""
    "^FF0000#{amount} #{Rathena.getitemname(item)}#{plural}^000000"
  end

  defp thousands(fee) when fee >= 1000, do: "#{div(fee, 1000)},000"
  defp thousands(fee), do: "#{fee}"

  defp weapon?(ctx, item),
    do: Bitwise.band(getiteminfo(ctx, item, @item_locations), @right_hand) != 0

  defp warning(ctx, true) do
    ctx
    |> mes("I can try to add a slot now if you have the required items and zeny.")
    |> mes("However, you should know that there's a chance that I might fail.")
    |> mes("Therefore, I need to give you a fair warning...")
    |> next()
    |> mes("[Seiyablem]")
    |> mes(
      "If this attempt to add a Slot to your Weapon fails, then the ^FF0000Weapon^000000, ^FF0000and any Cards compounded to it will be destroyed^000000."
    )
  end

  defp warning(ctx, false) do
    ctx
    |> mes(
      "If you have all the required materials, my zeny service fee and the Armor, then we can go ahead with the Slot Addition attempt."
    )
    |> mes("But before that, I must warn you of the risk.")
    |> next()
    |> mes("[Seiyablem]")
    |> mes(
      "If this attempt to add a Slot to your Armor fails, then the ^FF0000Armor^000000, ^FF0000it's upgrades^000000 ^FF0000and any Cards compounded to it will be destroyed^000000."
    )
  end

  defp answer(ctx, 1, offer) do
    if prepared?(ctx, offer) do
      attempt(ctx, offer)
    else
      ctx
      |> mes("[Seiyablem]")
      |> mes(
        "I'd like to go ahead with this Slot Addition attempt, but you're missing a few things."
      )
      |> mes("You sure that you have the equipment, required materials and the zeny?")
      |> close()
    end
  end

  defp answer(ctx, 2, _offer) do
    ctx
    |> mes("[Seiyablem]")
    |> mes("Need some time to think about it, huh?")
    |> mes("Alright, I can understand.")
    |> mes("Just remember that life's no fun if you're always playing it safe~")
    |> close()
  end

  defp answer(ctx, _choice, _offer), do: ctx

  defp prepared?(ctx, offer) do
    zeny(ctx) >= offer.fee * 1000 and
      Enum.all?(offer.materials, fn [item, amount] -> count_item(ctx, item) >= amount end) and
      count_item(ctx, offer.item) > 0
  end

  defp attempt(ctx, offer) do
    ctx =
      ctx
      |> mes("[Seiyablem]")
      |> mes("Alright then, let the work begin!")
      |> mes("You'd better pray for a successful result.")
      |> next()

    roll = Enum.random(1..100)

    if roll > offer.roll_above and roll < offer.roll_below,
      do: succeed(ctx, offer),
      else: fail(ctx, offer)
  end

  defp succeed(ctx, offer) do
    ctx
    |> specialeffect(if offer.roll_below == @s_class_roll_below, do: :lord, else: :sanctuary)
    |> mes("[Seiyablem]")
    |> mes("Great, it seems to be successful.")
    |> mes("It looks pretty well done. Congratulations!")
    |> consume(offer)
    |> give_item(offer.slotted_item, 1)
    |> next()
    |> mes("[Seiyablem]")
    |> mes("See you again, buddy!")
    |> close()
  end

  defp fail(ctx, offer) do
    ctx
    |> specialeffect(:sui_explosion)
    |> mes("[Seiyablem]")
    |> mes("Wah! ...I am so sorry, it failed.")
    |> mes("However, I am completely innocent.")
    |> mes("This is your luck, and it is destined by god, okay?")
    |> mes("Don't be so disappointed, and try next time.")
    |> consume(offer)
    |> next()
    |> mes("[Seiyablem]")
    |> mes("I wish you good luck next time!")
    |> close()
  end

  defp consume(ctx, offer) do
    offer.materials
    |> Enum.reduce(delitem(ctx, offer.item, 1), fn [item, amount], ctx ->
      delitem(ctx, item, amount)
    end)
    |> pay_zeny(offer.fee * 1000)
  end
end
