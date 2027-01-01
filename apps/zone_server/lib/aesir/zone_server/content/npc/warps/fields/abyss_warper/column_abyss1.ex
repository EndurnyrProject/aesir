defmodule Aesir.ZoneServer.Content.Npc.Warps.Fields.AbyssWarper.ColumnAbyss1 do
  @moduledoc """
  Lake column that opens the Abyss Lake portal in exchange for dragon body parts.

  ## Behavior

  - Offers a choice only to players carrying a Dragon Canine, a Dragon Scale and a Dragon Tail.
  - Inserting the parts consumes one of each, opens the portal and warps the player next to it.
  - Eating the parts consumes one of each and costs 10% HP.

  ## Credits

  - Original from rAthena, authors and Contributors
    - erKURITA
    - Nexon
    - Silent
    - Lupus
    - SinSloth
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Target the eating player's character ID for the hungry emote. `playerattached()` returns an account ID.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "hu_fild05",
        x: 168,
        y: 304,
        dir: 0,
        sprite: 111,
        name: "Column",
        scope: :shared,
        unique_name: "Column#abyss1"
      }
    ]

  @dragon_canine 1035
  @dragon_scale 1036
  @dragon_tail 1037

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> mes("^3355FFThere are 3 oddly")
      |> mes("shaped grooves on")
      |> mes("the surface of this")
      |> mes("column. It seems that")
      |> mes("certain dragon body parts")
      |> mes("would fit perfectly into")
      |> mes("the column grooves.^000000")

    if dragon_parts?(ctx), do: offer_dragon_parts(ctx), else: close(ctx)
  end

  defp dragon_parts?(ctx) do
    count_item(ctx, @dragon_canine) > 0 and count_item(ctx, @dragon_scale) > 0 and
      count_item(ctx, @dragon_tail) > 0
  end

  defp offer_dragon_parts(ctx) do
    {ctx, choice} =
      ctx |> next() |> select(["Insert Dragon Body Parts", "Eat Dragon Body Parts"])

    case choice do
      1 -> insert_dragon_parts(ctx)
      2 -> eat_dragon_parts(ctx)
      _ -> ctx
    end
  end

  defp insert_dragon_parts(ctx) do
    ctx
    |> mes("^3355FFYou carefully place a")
    |> mes("Dragon Canine into one of")
    |> mes("the grooves, and then you")
    |> mes("hear a powerful rumbling")
    |> mes("from within the column.^000000")
    |> specialeffect(:windhit)
    |> next()
    |> mes("^3355FFYou slowly insert a")
    |> mes("Dragon Scale into another")
    |> mes("of the column's grooves,")
    |> mes("trigerring another small")
    |> mes("tremor from the column.^000000")
    |> specialeffect(:windhit)
    |> next()
    |> mes("^3355FFYou cautiously insert")
    |> mes("a Dragon Tail into the")
    |> mes("final groove. Lights shine")
    |> mes("forth from cracks in the")
    |> mes("column's surface...^000000")
    |> specialeffect(:windhit)
    |> next()
    |> mes("^3355FFThe ground beneath")
    |> mes("your feet begins to")
    |> mes("violently shake.^000000")
    |> specialeffect(:bowlingbash)
    |> donpcevent("AbyssWarp::OnWarp")
    |> specialeffect2(:portal)
    |> consume_dragon_parts()
    |> close2()
    |> warp("hu_fild05", 184, 204)
  end

  defp eat_dragon_parts(ctx) do
    ctx
    |> mes("^3355FFYou gingerly place a")
    |> mes("Dragon's Canine, a Dragon")
    |> mes("Scale, and a Dragon Tail into")
    |> mes("your mouth and slowly begin")
    |> mes("to chew. Nothing happens")
    |> mes("and the taste of these items")
    |> mes("is surprisingly putrid.^000000")
    |> next()
    |> emotion(:hungry, getcharid(ctx, 0))
    |> consume_dragon_parts()
    |> percent_heal(hp: -10, sp: 0)
    |> close()
  end

  defp consume_dragon_parts(ctx) do
    ctx
    |> delitem(@dragon_canine, 1)
    |> delitem(@dragon_scale, 1)
    |> delitem(@dragon_tail, 1)
  end
end
