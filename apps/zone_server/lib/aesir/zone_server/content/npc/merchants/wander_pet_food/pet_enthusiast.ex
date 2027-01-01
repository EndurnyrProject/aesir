defmodule Aesir.ZoneServer.Content.Npc.Merchants.WanderPetFood.PetEnthusiast do
  @moduledoc """
  Animal lover who trades for Spirit Liquor, the food of Wanderer pets.

  ## Behavior

  - Exchanges 20 Broken Liquor Jars and 1 Alcohol for 20 Spirit Liquor.
  - Tells players without the materials what to bring and where the jars come from.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Dev Team

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prontera",
        x: 218,
        y: 218,
        dir: 3,
        sprite: 96,
        name: "Pet Enthusiast",
        scope: :shared
      }
    ]

  @broken_liquor_jar 7158
  @alcohol 970
  @spirit_liquor 7824

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Pet Enthusiast Jenny]")
      |> mes("Oh, Hi there!")
      |> mes("Are you a lover of animals like I am?")
      |> next()
      |> mes("[Pet Enthusiast Jenny]")
      |> mes("I know that it's really hard to keep your cute pets happy.")
      |> mes("All it takes is the right kind of food.")
      |> next()
      |> mes("[Pet Enthusiast Jenny]")
      |> mes("I know that sometimes it is really hard to get the right food for your pet.")
      |> next()
      |> mes("[Pet Enthusiast Jenny]")
      |> mes("Do you have any food that you are looking for?")
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 -> help_find_food(ctx)
      2 -> close(ctx)
      _ -> ctx
    end
  end

  defp help_find_food(ctx) do
    if count_item(ctx, @broken_liquor_jar) >= 20 and count_item(ctx, @alcohol) >= 1,
      do: offer_exchange(ctx),
      else: explain_exchange(ctx)
  end

  defp offer_exchange(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Pet Enthusiast Jenny]")
      |> mes("Oh, you have ^ff000020 Broken Liquor Jar^000000s and ^ff00001 Alcohol^000000!")
      |> mes("Do you want to exchange them for")
      |> mes("^ff000020 Spirit Liquor^000000 for your Wanderer pet?")
      |> next()
      |> select(["Yes, please!", "No thank you."])

    case choice do
      1 ->
        ctx
        |> mes("[Pet Enthusiast Jenny]")
        |> mes("Ok here you go then.")
        |> mes("I hope it keeps your")
        |> mes("cute pet happy.")
        |> delitem(@broken_liquor_jar, 20)
        |> delitem(@alcohol, 1)
        |> give_item(@spirit_liquor, 20)
        |> close()

      2 ->
        ctx
        |> mes("[Pet Enthusiast Jenny]")
        |> mes("Hehe, well just let me know if you change your mind.")
        |> close()

      _ ->
        ctx
    end
  end

  defp explain_exchange(ctx) do
    ctx
    |> mes("[Pet Enthusiast Jenny]")
    |> mes("Actually, right now I can help you get Spirit Liquor for Wanderer pets.")
    |> next()
    |> mes("[Pet Enthusiast Jenny]")
    |> mes(
      "All you have to do is bring me ^FF0000 20 Broken Liquor Jars^000000 and ^FF0000 1 Alcohol^000000."
    )
    |> mes("I can give you ^FF0000 20 Spirit Liquor^000000 for that.")
    |> next()
    |> mes("You can get the Broken Liquor Jars from Tengu monsters in Amatsu dungeon.")
    |> close()
  end
end
