defmodule Aesir.ZoneServer.Content.Npc.Other.ComodoGambling.SuspiciousGuy do
  @moduledoc """
  Cain offers a tip about Kachua’s diamond collection.

  ## Behavior

  - Gives Thief-line characters the tip for free and proposes a mock robbery.
  - Charges other customers 500 zeny at the end of the tip.

  ## Credits

  - Original from rAthena by Reddozen, Cypress and Zefris
  - Contributors: MasterOfMuppets, Lupus, ultramage, Paradox924X, L0ne_W0lf, Kisuka, Masao,
    Euphy and Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/comodo_gambling.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "comodo",
        x: 210,
        y: 154,
        dir: 2,
        sprite: 118,
        name: "Suspicious Guy",
        scope: :shared,
        unique_name: "Suspicious Guy#cmd"
      }
    ]

  @impl true
  def on_talk(ctx) do
    if base_class(ctx) == :thief, do: free_tip(ctx), else: offer_tip(ctx)
  end

  defp free_tip(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Cain]")
      |> mes("Heeeey...")
      |> mes(
        "It seems we share the same line of work, you and me. Heh heh, lemme give you a hot tip."
      )
      |> next()
      |> mes("[Cain]")
      |> mes(
        "I've been charging other people for this information, but since, shall we say, we work in the same professional field, I don't have the heart to take your zeny."
      )
      |> next()
      |> mes("[Cain]")
      |> mes("You see that lady over there?")
      |> mes(
        "She's just totally in love with diamonds. And from what my sources tell me, she's loaded. Tons and tons of valuables."
      )
      |> next()
      |> mes("[Cain]")
      |> mes("I'm talkin' rare items.")
      |> mes(
        "I took the liberty of sneaking a peek at what she owns, and saw she's got a helmet with goat horns and even a crown! She's so rich it's ridiculous!"
      )
      |> next()
      |> mes("[Cain]")
      |> mes(
        "The buzz that's been going around is that she's got a cache of rare equipment and weapons too! So whaddya say? Wanna be partners in crime and rob her house?"
      )
      |> next()
      |> select(["No, thanks.", "Sweet, I'm in!"])

    case choice do
      1 ->
        ctx
        |> mes("[Cain]")
        |> mes("Wha...?")
        |> mes(
          "C'mon! I thought pilfering was something you do! Aw well, I'm gonna do it, but stay hushed on this, got it?"
        )
        |> close()

      2 ->
        ctx
        |> mes("[Cain]")
        |> mes("Ha ha ha!")
        |> mes("...^660000Dork^000000!")
        |> mes("I'm just jivin'")
        |> mes("sp fuggedabout it!")
        |> next()
        |> mes("[Cain]")
        |> mes(
          "Ah right. Supposedly, there's a mountain where tons of diamonds are buried. A pal o' mine says there's a mine near the mountain too, so I guess if you went to the mine, you'd find Diamonds."
        )
        |> next()
        |> mes("[Cain]")
        |> mes(
          "I guess it can't hurt to gather some Diamonds there and try to exchange them for whatever the old lady's got. Take care, pal~"
        )
        |> close()

      _ ->
        ctx
    end
  end

  defp offer_tip(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Cain]")
      |> mes("Hey...")
      |> mes("I got a hot tip for you.")
      |> mes("It'll just cost you 500 zeny")
      |> mes("and trust me, it's worth it.")
      |> mes("So whaddya say...?")
      |> next()
      |> select(["Alright.", "No, thanks."])

    case choice do
      1 ->
        sell_tip(ctx)

      2 ->
        ctx
        |> mes("[Cain]")
        |> mes("Hey hey!")
        |> mes(
          "What are you, a cheapskate? You understand that everything has its price and this information is so worth it. C'mon, you can't pass this up, can you?"
        )
        |> close()

      _ ->
        ctx
    end
  end

  defp sell_tip(ctx) do
    if zeny(ctx) >= 500 do
      ctx
      |> mes("[Cain]")
      |> mes(
        "You see that lady over there? She's just totally in love with diamonds. And from what my sources tell me, she's loaded. Tons and tons of valuables."
      )
      |> next()
      |> mes("[Cain]")
      |> mes("I'm talkin' rare items.")
      |> mes(
        "I took the liberty of sneaking a peek at what she owns, and saw she's got a helmet with goat horns and even a crown! She's so rich it's ridiculous!"
      )
      |> next()
      |> mes("[Cain]")
      |> mes(
        "There's a chance that rare equipment and weapons might be yours! She'll give anything for a 3 carat diamond. So if you have any of those, you might as well see her."
      )
      |> next()
      |> mes("[Cain]")
      |> mes("Ah right. Supposedly, there's a mountain where tons of diamonds")
      |> mes(
        "are buried. A pal o' mine says there's a mine near the mountain too, so I guess if you went to the mine, you'd find Diamonds."
      )
      |> next()
      |> mes("[Cain]")
      |> mes(
        "I guess it can't hurt to gather some Diamonds there and try to exchange them for whatever the old lady's got. Take care, pal~"
      )
      |> pay_zeny(500)
      |> close()
    else
      ctx
      |> mes("[Cain]")
      |> mes("What the hell?!")
      |> mes(
        "Don't you have any money? Didn't I say 500 zeny? Hey man, info like this doesn't come cheap!"
      )
      |> close()
    end
  end
end
