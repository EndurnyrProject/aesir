defmodule Aesir.ZoneServer.Content.Npc.Warps.Fields.AbyssWarper.ColumnAbyss2 do
  @moduledoc """
  Column near the Abyss Lake portal that sends players back across the lake.

  ## Behavior

  - Talking to it or stepping next to it starts the dialogue.
  - Touching the groove and removing its item warp the player to different spots on the same map.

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
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "hu_fild05",
        x: 171,
        y: 211,
        dir: 0,
        sprite: 111,
        name: "Column",
        scope: :shared,
        unique_name: "Column#abyss2",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("^3355FFThis column looks")
      |> mes("very similar to the")
      |> mes("one you've seen in")
      |> mes("the lake. There is")
      |> mes("a conspicious blue")
      |> mes("groove on its surface.^000000")
      |> next()
      |> select(["Touch the Groove", "Remove Item from Groove"])

    case choice do
      1 -> touch_groove(ctx)
      2 -> remove_item(ctx)
      _ -> ctx
    end
  end

  defp touch_groove(ctx) do
    ctx
    |> mes("^3355FF*Clatter Clatter*^000000")
    |> next()
    |> mes("^3355FFThe light emanating from")
    |> mes("the groove distorts and")
    |> mes("the column starts to shake.")
    |> mes("You hear a faint rumbling")
    |> mes("from inside the column.^000000")
    |> specialeffect(:windhit)
    |> next()
    |> mes("*Ggghhhhhzzzz!*")
    |> mes("*BAM!*")
    |> next()
    |> mes("^3355FFThe light shining from")
    |> mes("the column's groove grows")
    |> mes("brighter as you feel the")
    |> mes("ground beneath your feet")
    |> mes("begin to slowly sink away...^000000")
    |> next()
    |> specialeffect(:bowlingbash)
    |> specialeffect2(:portal)
    |> close2()
    |> warp("hu_fild05", 169, 305)
  end

  defp remove_item(ctx) do
    ctx
    |> mes("^3355FF*Ppppsssh!*")
    |> mes("You accidentally")
    |> mes("broke the item.^000000")
    |> specialeffect(:windhit)
    |> next()
    |> mes("^3355FF*Gggggggghhhhhhhhzzzzzzjjjjhh!*^000000")
    |> next()
    |> mes("^3355FFThe light emanating from")
    |> mes("the groove distorts and")
    |> mes("the column starts to shake.")
    |> mes("The tremors in the ground")
    |> mes("make it difficult to stand")
    |> mes("steadily, but suddently you")
    |> mes("are warped somewhere else...^000000")
    |> next()
    |> specialeffect(:bowlingbash)
    |> specialeffect2(:portal)
    |> close2()
    |> warp("hu_fild05", 157, 284)
  end
end
