defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2008Headgears.OrcLady do
  @moduledoc """
  Aite, an Orc Lady in the Orc Village who weaves Bride's Corollas.

  ## Behavior

  - Starts the conversation when a player walks close, as well as when clicked
  - Trades a Bride's Corolla for 1 Silk Ribbon and 1,000 Maneater Blossoms
  - Running away from her moves the player out to the Geffen fields

  ## Credits

  - Original from rAthena, authors and Contributors
    - Masao
    - Muad_Dib

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "in_orcs01",
        x: 119,
        y: 106,
        dir: 3,
        sprite: 1273,
        name: "Orc Lady",
        scope: :shared,
        unique_name: "Orc Lady#2008hat03",
        trigger: {2, 2}
      }
    ]

  @impl true
  def on_event("OnTouch", ctx), do: approach(ctx)

  @impl true
  def on_talk(ctx), do: approach(ctx)

  defp approach(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("This Orc Lady is absorbed in something.")
      |> mes("I don't know what she's making...but she wouldn't notice me even I walk up on her.")
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("Should I talk to her?...Uh..Do we even understand eachother?")
      |> next()
      |> mes("THe Orc Lady suddenly turns around looking surprised.")
      |> mes("A Maneater Blossom fell on the ground out of her hands.")
      |> next()
      |> select(["Pick up the flowers for Orc Lady.", "Run away!"])

    case choice do
      1 ->
        pick_up_flowers(ctx)

      2 ->
        ctx
        |> mes("[#{char_name(ctx, 0)}]")
        |> mes("Let's run away while she's still in shock.")
        |> close2()
        |> warp("gef_fild10", 223, 203)

      _ ->
        ctx
    end
  end

  defp pick_up_flowers(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Orc Lady]")
      |> mes(".. ...")
      |> mes("Adventurer with weapon helps Orc?")
      |> mes("You weirdo.")
      |> mes("My name is Aite-Nah-Zir-Be.")
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("Surprisingly the Orc Lady introduced herself to me.")
      |> mes("How should I react?")
      |> next()
      |> select(["Ask her what she was up to.", "Say good bye."])

    case choice do
      1 ->
        request_corolla(ctx)

      2 ->
        ctx
        |> mes("[#{char_name(ctx, 0)}]")
        |> mes("I nodded goodbye to her with a smile on my face saying nothing.")
        |> mes("She nodded back to be as if she understood that was my good bye.")
        |> close()

      _ ->
        ctx
    end
  end

  defp request_corolla(ctx) do
    {ctx, _choice} =
      ctx
      |> mes("[Aite]")
      |> mes("I'm making a Corolla.")
      |> mes("Weaving the flower...with a ribbon..")
      |> mes("Brides...wear...Corollas..")
      |> next()
      |> select(["Would you make one for me?"])

    if count_item(ctx, 10007) >= 1 and count_item(ctx, 1032) >= 1000 do
      ctx
      |> mes("[Aite]")
      |> mes(".. Materials..you..have..")
      |> mes("..Too much time to make one.")
      |> next()
      |> mes("[Aite]")
      |> mes("Trade with you.. the one I just made.")
      |> mes("But you, weirdo.")
      |> mes("You humans are hard...to...understand.")
      |> delitem(10007, 1)
      |> delitem(1032, 1000)
      |> give_item(5436, 1)
      |> close()
    else
      ctx
      |> mes("[Aite]")
      |> mes("I need... Silk... Ribbon.")
      |> mes("1,000 Maneater Blossoms..")
      |> mes("Bring me....")
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("(^4d4dff Silk Ribbon and 1,000 Maneater Blossoms^000000, huh..)")
      |> mes("Got it. I will go and bring back the materials.")
      |> close()
    end
  end
end
