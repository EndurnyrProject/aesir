defmodule Aesir.ZoneServer.Content.Npc.PreRe.Merchants.HairDyer.Jovovich do
  @moduledoc """
  Jovovich, the hair dyer of the Prontera beauty salon.

  ## Behavior

  - Dyes hair in one of eight colors for 1,000 zeny and one matching Dyestuffs item.
  - Asks for a different color when the player already wears the chosen one, at no cost.
  - Offers another color after each dye, and ends the visit when the player is satisfied, keeps
    their color, or lacks the Dyestuffs or the fee.
  - Explains the price and the benefits of dyed hair.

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
  - Fixed swapped item ids: the original took item 978 for violet and 981 for blue, while its own
    comments name them `Violet_Dyestuffs` and `Cobaltblue_Dyestuffs`. Those items are 981 and
    978, so violet now takes Violet Dyestuffs and blue takes Cobaltblue Dyestuffs.
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{map: "prt_in", x: 243, y: 168, dir: 4, sprite: 91, name: "Jovovich", scope: :pre_renewal}
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @fee 1000

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Hairdresser Jovovich]")
      |> mes("Welcome~!")
      |> mes("How may I help you?")
      |> next()
      |> mes("[Hairdresser Jovovich]")
      |> comment_on_hair()
      |> next()
      |> select(["Dye Hair", "Tips and Information", "Cancel"])

    case choice do
      1 -> present_colors(ctx)
      2 -> explain_dyeing(ctx)
      3 -> say_goodbye(ctx)
      _ -> ctx
    end
  end

  defp comment_on_hair(ctx) do
    cond do
      sex(ctx) == 1 ->
        mes(
          ctx,
          "Oh, no! Your hair is damaged. It seems as if you may need professional treatment. Come sit over here, please. Come."
        )

      Enum.random(0..19) > 11 ->
        ctx
        |> mes(
          "Eh!? Oh my! Oh no no no no! Your hair is sooo damaged! It's not good if you leave your hair like this."
        )
        |> next()
        |> mes("[Hairdresser Jovovich]")
        |> mes("Would you let me treat your hair? Please?")

      true ->
        mes(
          ctx,
          "Wow! Your hair would be perfect once it's dyed~ How about dying your hair for a change?"
        )
    end
  end

  defp present_colors(ctx) do
    ctx
    |> mes("[Hairdresser Jovovich]")
    |> mes("Yes yes, good choice~")
    |> mes(
      "Well then, this is your chance for a make-over, your chance to blossom in beauty! Choose the color you would like."
    )
    |> next()
    |> choose_color(:first_dye)
  end

  defp explain_dyeing(ctx) do
    ctx
    |> mes("[Hairdresser Jovovich]")
    |> mes(
      "When you're feeling down , when you get dumped, when you want to impress someone, or even when you just want to stand out..."
    )
    |> next()
    |> mes("[Hairdresser Jovovich]")
    |> mes(
      "For that special place and time, wouldn't you want a hairstyle of your very own? As long as you have the appropriate dyestuffs, I will make your hair look wonderful."
    )
    |> next()
    |> mes("[Hairdresser Jovovich]")
    |> mes(
      "And try not to worry too much about the fee. Acquiring beauty is the same as acquiring everything. Hehe~"
    )
    |> next()
    |> mes("[Hairdresser Jovovich]")
    |> mes("* Fees and Information *")
    |> mes("- 1 Dyestuffs item of the color of hair you want.")
    |> mes("- 1000 zeny fee.")
    |> close()
  end

  defp say_goodbye(ctx) do
    ctx
    |> mes("[Hairdresser Jovovich]")
    |> mes("Men or Women...")
    |> mes("Everyone has the right and obligation to be beautiful.")
    |> close()
  end

  defp choose_color(ctx, stage) do
    {ctx, choice} =
      select(ctx, [
        "Red, please.",
        "Yellow, please.",
        "Violet, please.",
        "Orange, please.",
        "Green, please.",
        "Blue, please.",
        "White, please.",
        "Black, please.",
        "Actually, I like my hair as it is."
      ])

    case choice do
      color when color in 1..8 -> dye_hair(ctx, dye(color), stage)
      9 -> keep_color(ctx, stage)
      _ -> ctx
    end
  end

  # Menu choice to {hair palette, Dyestuffs item, color name}.
  defp dye(1), do: {8, 975, "red"}
  defp dye(2), do: {1, 976, "yellow"}
  defp dye(3), do: {2, 981, "violet"}
  defp dye(4), do: {3, 980, "orange"}
  defp dye(5), do: {4, 979, "green"}
  defp dye(6), do: {5, 978, "blue"}
  defp dye(7), do: {6, 982, "white"}
  defp dye(8), do: {7, 983, "black"}

  defp dye_hair(ctx, {palette, dyestuffs, color}, stage) do
    cond do
      getlook(ctx, 6) == palette ->
        ctx
        |> mes("[Hairdresser Jovovich]")
        |> mes("Eh? But that's the hair color you already have. Please choose a different color.")
        |> next()
        |> choose_color(stage)

      count_item(ctx, dyestuffs) == 0 ->
        ctx
        |> mes("[Hairdresser Jovovich]")
        |> mes(
          "Eh?! But you need the item '#{Rathena.getitemname(dyestuffs)}' to dye your hair #{color}..."
        )
        |> close()

      zeny(ctx) < @fee ->
        ctx
        |> mes("[Hairdresser Jovovich]")
        |> mes("The fee is 1000 zeny. Do you not have enough...?")
        |> close()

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
      |> mes("[Hairdresser Jovovich]")
      |> mes("What do you think? Did you want a different color?")
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 ->
        ctx
        |> mes("[Hairdresser Jovovich]")
        |> mes("Okay! Choose the color that you would like.")
        |> next()
        |> choose_color(:another_dye)

      _ ->
        ctx
        |> mes("[Hairdresser Jovovich]")
        |> mes(
          "Hmm, I'm sort of disappointed. I wanted to do a better job. But I promise I'll do it better next time. Please come again~"
        )
        |> close()
    end
  end

  defp keep_color(ctx, :first_dye) do
    ctx
    |> mes("[Hairdresser Jovovich]")
    |> mes("Eehh~? You're not going to dye your hair? I'm a little sad...")
    |> close()
  end

  defp keep_color(ctx, :another_dye) do
    ctx
    |> mes("[Hairdresser Jovovich]")
    |> mes("You must like your hair color~")
    |> close()
  end
end
