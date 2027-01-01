defmodule Aesir.ZoneServer.Content.Npc.Merchants.ElementalTrader.Alchemist do
  @moduledoc """
  Laspuchin Gregory, a fugitive Alchemist who converts one kind of enchant stone into another.

  ## Behavior

  - Trades 8 stones of one kind for a Mystic Frozen, a Great Nature or a Flame Heart.
  - Asks for 12 stones when the player wants a Rough Wind.
  - Scolds players who bring too few stones or none at all.

  ## Credits

  - Original from rAthena, authors and contributors:
    - rAthena Team
    - MasterOfMuppets
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "ama_in02",
        x: 61,
        y: 27,
        dir: 7,
        sprite: 749,
        name: "Alchemist",
        scope: :shared,
        unique_name: "Alchemist#ama"
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @mystic_frozen 995
  @great_nature 997
  @flame_heart 994
  @rough_wind 996
  @stones [@mystic_frozen, @great_nature, @flame_heart, @rough_wind]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Laspuchin Gregory]")
      |> mes("KeekeekeeKeheheh.")
      |> mes("This is amazing!")
      |> mes("The results are extraordinary!!")
      |> next()
      |> mes("[Laspuchin Gregory]")
      |> mes("Using my skills in this distant")
      |> mes("land was unexpected...")
      |> mes("Keheheh... The lord of palace")
      |> mes("was quite accomodating.")
      |> next()
      |> mes("[Laspuchin Gregory]")
      |> mes("Oops, I better be careful...")
      |> mes("If the guild finds out my")
      |> mes("location, stupid Myster will")
      |> mes("get mad at me. Kehehehkeh...")
      |> next()
      |> mes("[Laspuchin Gregory]")
      |> mes("What? Wanna say something?")
      |> mes("If you are here for tourism,")
      |> mes("enjoy your day off, then go back to your hometown.")
      |> mes("Keekeekee... Or else,")
      |> mes("I will let you taste my acid bottle...!")
      |> next()
      |> select(["Please, excuse me", "Do you need help?"])

    if choice == 1 do
      ctx
      |> mes("[Laspuchin Gregory]")
      |> mes("Keheheh... Did you hear")
      |> mes("what I said? It would be")
      |> mes("better to forget...")
      |> mes("Keekeekeekeekee...")
      |> close()
    else
      ask_for_stones(ctx)
    end
  end

  defp ask_for_stones(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Laspuchin Gregory]")
      |> mes("Help, eh?...")
      |> mes("Now that I think about it...")
      |> mes("I need some items right now...")
      |> mes("Keeheeheekeehee...")
      |> next()
      |> mes("[Laspuchin Gregory]")
      |> mes("Sir Laspuchin needs some")
      |> mes("enchant stones for an experiment.")
      |> mes("I will use it efficiently...")
      |> mes("Do you have them now?")
      |> next()
      |> select(["Nope", "I got some"])

    if choice == 1, do: explain_request(ctx), else: ask_offered_stone(ctx)
  end

  defp explain_request(ctx) do
    ctx
    |> mes("[Laspuchin Gregory]")
    |> mes("Then, find 8 stones of one kind.")
    |> mes("If you bring 8 of one kind of")
    |> mes("enchant stones, I will change it")
    |> mes("to a better one...")
    |> next()
    |> mes("[Laspuchin Gregory]")
    |> mes("Then, find 8 stones of one kind.")
    |> mes("not the round gemstones but")
    |> mes("enchant stones.")
    |> mes("If you bring the wrong stones,")
    |> mes("I will throw a flame bottle!")
    |> next()
    |> mes("[Laspuchin Gregory]")
    |> mes("Bring me stones, slave~!!")
    |> mes("And keep your promise! Kehehehkehkeh...")
    |> close()
  end

  defp ask_offered_stone(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Laspuchin Gregory]")
      |> mes("Uh-huh, what did you bring?")
      |> next()
      |> select(["Mystic Frozen", "Great Nature", "Flame Heart", "Rough Wind"])

    offered = Enum.at(@stones, choice - 1)
    held = count_item(ctx, offered)
    ctx = mes(ctx, "[Laspuchin Gregory]")

    cond do
      held > 7 ->
        ask_wanted_stone(ctx, offered)

      held > 0 ->
        ctx
        |> mes("You can't help Laspuchin with just a couple")
        |> mes("of enchant stones... I said 8!")
        |> mes("Bring me just 8 stones!")
        |> mes("Keheheh.....")
        |> next()
        |> mes("[Laspuchin Gregory]")
        |> mes("Bring me stones, slave~!!")
        |> mes("And keep your promise! Keheheheheh...")
        |> close()

      true ->
        ctx
        |> mes("Keheheh~ Check your pockets")
        |> mes("before you tell me")
        |> mes("how foolish you are.....")
        |> next()
        |> mes("[Laspuchin Gregory]")
        |> mes("Bring me stones! You said you are going to help me!")
        |> mes("Keep your promises! Kehehehkehkeh...")
        |> close()
    end
  end

  defp ask_wanted_stone(ctx, offered) do
    {ctx, choice} =
      ctx
      |> mes("I will take 8 of them and")
      |> mes("give you an enchant stone.")
      |> mes("How's that sound?")
      |> mes("Keheheh.....")
      |> next()
      |> mes("[Laspuchin Gregory]")
      |> mes("HeeHee, what do you want? Choose one!")
      |> next()
      |> select(Enum.map(@stones, &wanted_label(&1, offered)) ++ ["Cancel the trade"])

    ctx = mes(ctx, "[Laspuchin Gregory]")

    case Enum.at(@stones, choice - 1) do
      nil ->
        ctx
        |> mes("Oh, well.")
        |> mes("Don't tell anyone about my location...")
        |> mes("Keheheh...after all, you did promise~")
        |> close()

      @rough_wind ->
        trade_for_rough_wind(ctx, offered)

      wanted ->
        ctx
        |> delitem(offered, 8)
        |> give_item(wanted, 1)
        |> mes("Keheheh! You've chosen a good one!")
        |> mes("Use it well...")
        |> mes("Bring me other stones if you have them!")
        |> close()
    end
  end

  # An empty label hides the option but keeps the numbering of the others.
  defp wanted_label(offered, offered), do: ""
  defp wanted_label(stone, _offered), do: Rathena.getitemname(stone)

  defp trade_for_rough_wind(ctx, offered) do
    if count_item(ctx, offered) > 11 do
      ctx
      |> delitem(offered, 12)
      |> give_item(@rough_wind, 1)
      |> mes("Kehhehheh, You know something?")
      |> mes("I don't have many of those")
      |> mes("so I'm going to take ^0000FF12^000000 of yours, okay?")
      |> mes("Of course, it is okay.")
      |> mes("It is an honor to help Laspuchin!")
      |> close()
    else
      ctx
      |> mes("Keheheh, You know something.")
      |> mes("I don't have many of these so")
      |> mes("I can't just get 8 of yours.")
      |> mes("If you want to change them to Rough Wind,")
      |> mes("bring me 4 more stones. 8 + 4 = 12...")
      |> mes("Requires ^0000FF12^000000 stones.")
      |> next()
      |> mes("[Laspuchin Gregory]")
      |> mes("Bring me stones, slave~!!")
      |> mes("And keep your promise! Kehheheheheh...")
      |> close()
    end
  end
end
