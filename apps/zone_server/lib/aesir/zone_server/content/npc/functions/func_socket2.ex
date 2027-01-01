defmodule Aesir.ZoneServer.Content.Npc.Functions.FuncSocket2 do
  @moduledoc """
  Leablem's slot addition attempt on one piece of equipment.

  ## Behavior

  - Names the materials and the zeny fee, with a different wording for one and for two materials,
    then warns that a failure takes everything.
  - An accepted attempt needs the fee, every material and the equipment; otherwise nothing is taken.
  - A roll from 1 to 100 strictly between the two bounds succeeds and gives the slotted version.
    The equipment, the materials and the fee are consumed on success and on failure.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Gepard
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/socket_enchant2.txt
  - LLM-assisted Elixir refactor
  - The transpiler read the right-hand equip location constant `EQP_HAND_R` as an unset character
    variable, so every weapon was called an armor. It is the location bit again.
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Rathena

  @item_locations 5
  @right_hand 2
  @steel 999

  @doc """
  Callable rAthena global function `Func_Socket2(item, slotted_item, roll_above, roll_below, fee,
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

    kind = kind(ctx, item)

    {ctx, choice} =
      ctx
      |> disable_items()
      |> mes("[Leablem]")
      |> requirements(Rathena.getitemname(item), thousands(fee), offer.materials)
      |> next()
      |> mes("[Leablem]")
      |> mes("Did you already bring all of them?")
      |> mes("For your information, if you fail to create a slot,")
      |> mes("you will lose all the item requirement as well as the target #{kind}.")
      |> mes(
        "Also remember, if the #{kind} has been upgraded, and has been inserted with a card,"
      )
      |> mes("you will lose them even if you succeed in creating a slot.")
      |> next()
      |> select(["Ask for slot creation.", "Try next time."])

    throw({:script_end, answer(ctx, choice, offer)})
  end

  defp requirements(ctx, name, fee, [[item, amount], [extra_item, extra_amount]]) do
    ctx
    |> mes("#{name}... Okay, then you need to bring me")
    |> mes("^FF0000#{fee},000 zeny as service charge,")
    |> mes(
      "^FF0000#{amount}ea #{Rathena.getitemname(item)} and #{extra_amount}ea #{Rathena.getitemname(extra_item)}."
    )
    |> mes("^FF0000Of course, you need a #{name}.^000000")
  end

  defp requirements(ctx, name, fee, [[item, amount]]) do
    plural = if amount > 1 and item != @steel, do: "s", else: ""

    ctx
    |> mes("#{name}? Okay, then you need to bring me")
    |> mes(
      "^FF0000#{fee},000 zeny as service charge and #{amount} #{Rathena.getitemname(item)}#{plural} as the requirement."
    )
    |> mes("^FF0000Of course, don't forget to bring me a #{name}.")
    |> mes("^FF0000You should have all items.^000000")
  end

  defp thousands(fee) when fee >= 1000, do: "#{div(fee, 1000)},000"
  defp thousands(fee), do: "#{fee}"

  defp kind(ctx, item) do
    if Bitwise.band(getiteminfo(ctx, item, @item_locations), @right_hand) != 0,
      do: "weapon",
      else: "armor"
  end

  defp answer(ctx, 1, offer) do
    if prepared?(ctx, offer) do
      attempt(ctx, offer)
    else
      ctx
      |> mes("[Leablem]")
      |> mes("Are you stupid or what? You didn't bring all of the required items!")
      |> mes("Go bring them quick!")
      |> close()
    end
  end

  defp answer(ctx, 2, _offer) do
    ctx
    |> mes("[Leablem]")
    |> mes("See you next time.")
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
      |> mes("[Leablem]")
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
    |> specialeffect(:lord)
    |> mes("[Leablem]")
    |> mes("Great, it seems to be successful.")
    |> mes("It looks pretty well done. Congratulations!")
    |> consume(offer)
    |> give_item(offer.slotted_item, 1)
    |> next()
    |> mes("[Leablem]")
    |> mes("See you again, buddy!")
    |> close()
  end

  defp fail(ctx, offer) do
    ctx
    |> specialeffect(:sui_explosion)
    |> mes("[Leablem]")
    |> mes("Wah! ...I am so sorry, it failed.")
    |> mes("However, I am completely innocent.")
    |> mes("This is your luck, and it is destined by god, okay?")
    |> mes("Don't be so disappointed,")
    |> mes("and try next time.")
    |> consume(offer)
    |> next()
    |> mes("[Leablem]")
    |> mes("See you again, buddy!")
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
