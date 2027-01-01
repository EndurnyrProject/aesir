defmodule Aesir.ZoneServer.Content.Npc.Merchants.CashheadgearDye.Alora do
  @moduledoc """
  Alora, who recolors headgears with a Mysterious Dyestuff.

  ## Behavior

  - Asks for the kind of headgear, the wanted color and the headgear the player gives up.
  - Takes one Mysterious Dyestuff and the old headgear, and returns a clean one in the new color.
  - Refuses when both colors match or when the dyestuff or the headgear is missing.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Xantara
    - Maud_Dib

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - The script reads each color name with `sscanf`, which the transpiler left unsupported. It is
    the first word of the item name here, which is what the `"%s <headgear>"` format captures.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "prt_in", x: 253, y: 168, dir: 4, sprite: 862, name: "Alora", scope: :shared},
      %{
        map: "moc_para01",
        x: 21,
        y: 185,
        dir: 4,
        sprite: 862,
        name: "Alora",
        scope: :renewal,
        unique_name: "Alora#headgear_dye2"
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @mysterious_dyestuff 6220

  # The undyed headgear leads each list, except for wigs, which have no undyed version.
  @headgears [
    {"Mage Hat", [5027, 5242, 5241, 5240, 5239, 5238]},
    {"Beanie", [5076, 5237, 5236, 5235]},
    {"Drooping Cat", [5058, 5233, 5231, 5230, 5232, 5234]},
    {"Deviruchi Hat", [5038, 5227, 5228, 5229]},
    {"Wig", [5273, 5274, 5275, 5276]},
    {"Ribbon", [2208, 5191, 5192, 5193, 5194, 5195, 5196, 5197]},
    {"Magestic Goat", [2256, 5217]}
  ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Alora]")
      |> mes("Hello, I can change your headgear's color if you bring me a Mysterious Dyestuff.")
      |> next()
      |> mes("[Alora]")
      |> mes("Do you have a headgear that you would like to dye?")
      |> next()
      |> select(Enum.map(@headgears, &elem(&1, 0)) ++ ["Cancel"])

    case Enum.at(@headgears, choice - 1) do
      nil ->
        ctx
        |> mes("[Alora]")
        |> mes("Have a good journey adventurer!")
        |> mes(
          "If you ever are curious to try a new color on your Kafra headgear or the ones you found on your adventures please come to me!"
        )
        |> close()

      headgear ->
        ask_new_color(ctx, headgear)
    end
  end

  defp ask_new_color(ctx, {_kind, items} = headgear) do
    {ctx, choice} =
      ctx
      |> mes("[Alora]")
      |> mes("Okay, what color do you want to change it to?")
      |> next()
      |> select(color_labels(headgear) ++ ["Cancel"])

    case Enum.at(items, choice - 1) do
      nil ->
        ctx
        |> mes("[Alora]")
        |> mes("Oh, okay no problem!")
        |> close()

      dyed_item ->
        ask_old_headgear(ctx, headgear, dyed_item)
    end
  end

  defp color_labels({"Wig", [first | rest]}),
    do: [Rathena.getitemname(first) | Enum.map(rest, &color_name/1)]

  defp color_labels({_kind, [_undyed | dyed]}), do: ["Normal" | Enum.map(dyed, &color_name/1)]

  defp color_name(item), do: item |> Rathena.getitemname() |> String.split() |> hd()

  defp ask_old_headgear(ctx, {kind, [first | rest] = items}, dyed_item) do
    {ctx, choice} =
      ctx
      |> mes("[Alora]")
      |> mes("Oh I'm so excited aren't you?")
      |> mes("And just to be sure, what color is the #{kind} you want me to use?")
      |> next()
      |> mes("[Alora]")
      |> mes(
        "Please understand that I'm going to use the ^FF00001st #{kind} of that color in your inventory!^000000"
      )
      |> next()
      |> mes("[Alora]")
      |> mes(
        "Any upgrades and cards will be dissolved by the mysterious dye, so be sure you are ok with having a ^0000FF+0 #{Rathena.getitemname(dyed_item)} without any cards.^000000"
      )
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("Ok, thanks for the warning, I think I'll give you my")
      |> next()
      |> select([
        "Nevermind",
        "Normal #{Rathena.getitemname(first)}" | Enum.map(rest, &Rathena.getitemname/1)
      ])

    if choice == 1 do
      ctx
      |> mes("[Alora]")
      |> mes("It's best to be very sure, have a safe journey.")
      |> close()
    else
      dye_headgear(ctx, Enum.at(items, choice - 2), dyed_item)
    end
  end

  defp dye_headgear(ctx, same_item, same_item) do
    ctx
    |> mes("[Alora]")
    |> mes("Woah what happened?")
    |> close()
  end

  defp dye_headgear(ctx, old_item, dyed_item) do
    if count_item(ctx, @mysterious_dyestuff) == 0 or count_item(ctx, old_item) == 0 do
      ctx
      |> mes("[Alora]")
      |> mes("Oh my, you seem to be missing something.")
      |> close()
    else
      ctx
      |> mes("[Alora]")
      |> mes("Looks great doesn't it?!")
      |> mes("I hope you'll come back to dye more pretty headgears!")
      |> delitem(@mysterious_dyestuff, 1)
      |> delitem(old_item, 1)
      |> give_item(dyed_item, 1)
      |> close()
    end
  end
end
