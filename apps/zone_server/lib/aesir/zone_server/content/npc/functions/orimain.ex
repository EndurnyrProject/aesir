defmodule Aesir.ZoneServer.Content.Npc.Functions.Orimain do
  @moduledoc """
  Purifies Rough Oridecons and Rough Eluniums for the stonesmiths in town.

  ## Behavior

  - Turns the player away when they have no room for another item.
  - Trades 5 Rough Oridecons for an Oridecon, or 5 Rough Eluniums for an Elunium.
  - Explains the four Enchanted Stones used to forge elemental weapons.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Syrus22
    - dafide18
    - Skotlex
    - Xantara
    - Masao
    - Euphy
    - Atemo
    - Lemongrass

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/refine.txt
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx

  @capacity_probe [{1201, 1}]
  @rough_oridecon 756
  @rough_elunium 757
  @oridecon 984
  @elunium 985
  @rough_per_ore 5

  @doc """
  Callable rAthena global function `orimain(npc_name)`; throws `{:script_end, ctx}` once the
  conversation is over.
  """
  @spec call(Ctx.t(), [term()]) :: no_return()
  def call(ctx, args) do
    npc = "[#{Enum.at(args, 0, 0)}]"

    ctx =
      if checkweight(ctx, @capacity_probe) == 0,
        do: refuse_overloaded(ctx),
        else: offer_purification(ctx, npc)

    throw({:script_end, ctx})
  end

  defp refuse_overloaded(ctx) do
    ctx
    |> mes("- Wait a minute !! -")
    |> mes("- Currently you're carrying -")
    |> mes("- too many items with you. -")
    |> mes("- Please try again -")
    |> mes("- after you lose some weight. -")
    |> close()
  end

  defp offer_purification(ctx, npc) do
    {ctx, choice} =
      ctx
      |> mes(npc)
      |> mes("I can purify your")
      |> mes("Rough Oridecons or")
      |> mes("Rough Eluniums. I'll need")
      |> mes("5 Rough Stones to make")
      |> mes("1 pure one for you.")
      |> next()
      |> select(["Make Oridecon", "Make Elunium", "Ask about Enchanted Stones"])

    case choice do
      1 -> purify(ctx, npc, "Oridecon", @rough_oridecon, @oridecon)
      2 -> purify(ctx, npc, "Elunium", @rough_elunium, @elunium)
      3 -> explain_enchanted_stones(ctx, npc)
    end
  end

  defp purify(ctx, npc, ore_name, rough, ore) do
    if count_item(ctx, rough) >= @rough_per_ore do
      ctx
      |> delitem(rough, @rough_per_ore)
      |> give_item(ore, 1)
      |> mes(npc)
      |> mes("Here's your #{ore_name}.")
      |> mes("You're welcome to come")
      |> mes("back whenever you want.")
      |> close()
    else
      ctx
      |> mes(npc)
      |> mes("You're kidding me, right?")
      |> mes("I just told you that I need 5 Rough #{ore_name}s to make a pure #{ore_name}.")
      |> close()
    end
  end

  defp explain_enchanted_stones(ctx, npc) do
    ctx
    |> mes(npc)
    |> mes("Enchanted Stones...?")
    |> mes(
      "I've been a stonesmith for 20 years, so I've heard a lot about them. Supposedly, there are"
    )
    |> mes("four different kinds.")
    |> next()
    |> mes(npc)
    |> mes(
      "Each Enchanted Stone possesses one of the following elemental properties: Earth, Wind, Water and Fire."
    )
    |> next()
    |> mes(npc)
    |> mes(
      "If someone combines a Enchanted Stone with a weapon while smithing, that weapon will possess the same property as the Stone."
    )
    |> next()
    |> mes(npc)
    |> mes(
      "Needless to say, you need to have some smithing skill to produce this kind of elemental weapon."
    )
    |> close()
  end
end
