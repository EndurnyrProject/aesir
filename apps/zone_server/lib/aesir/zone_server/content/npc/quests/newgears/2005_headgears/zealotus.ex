defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.Zealotus do
  @moduledoc """
  Zealotus, the ruler of the Underground Prison, who seals a contract for her mask.

  ## Behavior

  - Sends players who humor her to restore the courage of her beloved Phendark, and repeats her
    advice until he is himself again.
  - Once Phendark has recovered, asks for 1 Cat's Eye, 1 Forbidden Red Candle and 30 Worn-Out Magic
    Scrolls.
  - With those items, seals the contract and grants a Zealotus Mask signed with the player's name,
    once per character.

  ## Credits

  - Original from rAthena, authors and Contributors
    - MasterOfMuppets
    - ultramage
    - L0ne_W0lf
    - Xantara
    - Muad_Dib
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "gl_prison1",
        x: 137,
        y: 138,
        dir: 5,
        sprite: 1200,
        name: "Zealotus",
        scope: :shared,
        unique_name: "Zealotus#LhzHat"
      }
    ]

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :ZLMASKQ, 0) do
      0 -> demand_submission(ctx)
      step when step in 1..5 -> urge_drastic_measures(ctx)
      6 -> offer_contract(ctx)
      7 -> review_contract_items(ctx)
      8 -> greet_contract_holder(ctx)
      _ -> ctx
    end
  end

  defp demand_submission(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Zealotus]")
      |> mes("Kneel, worm!")
      |> mes("As ruler of this")
      |> mes("Underground Prison,")
      |> mes("I command all who step")
      |> mes("into my private realm!")
      |> next()
      |> mes("[Zealotus]")
      |> mes("Resist, and you shall be")
      |> mes("punished! Grovel and kiss")
      |> mes("my feet, and perhaps you")
      |> mes("might be spared. Hohohohoho!")
      |> next()
      |> select(["Oh, your highness!", "Whatever."])

    case choice do
      1 -> lecture_on_power(ctx)
      2 -> scorn_mockery(ctx)
      _ -> ctx
    end
  end

  defp lecture_on_power(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Zealotus]")
      |> mes("The submissive woman is")
      |> mes("nothing but an ideal dream")
      |> mes("for the arrogant male! A true")
      |> mes("woman revels in her power to")
      |> mes("have her man do her bidding!")
      |> next()
      |> select(["Yes, it's so true!", "Boooo!"])

    case choice do
      1 -> entrust_phendark(ctx)
      2 -> curse_dissent(ctx)
      _ -> ctx
    end
  end

  defp entrust_phendark(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("However, in my lust for power, I may have inadventently crushed")
    |> mes("the spirits of my beloved a little too harshly. His pride crumbled,")
    |> mes("my man even cowers in front of the humans! It pains me to see it.")
    |> next()
    |> mes("[Zealotus]")
    |> mes("It is beneath me to ask")
    |> mes("this of you, but it will take")
    |> mes("a human like you to make")
    |> mes("him remember who he truly is,")
    |> mes("a proud creature of darkness")
    |> mes("who should fear only me!")
    |> next()
    |> mes("[Zealotus]")
    |> mes("Human. I offer you a small")
    |> mes("share of my power if you can")
    |> mes("take the pathetic, weeping lump")
    |> mes("of monster crying in the corner")
    |> mes("of this prison and make him")
    |> mes("realize his true nature.")
    |> set_char_var(:ZLMASKQ, 1)
    |> close()
  end

  defp curse_dissent(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("You dirty, dirty human...")
    |> mes("How dare you have an ")
    |> mes("opinion different than mine!")
    |> mes("No matter. The day will come")
    |> mes("when all of your race shall")
    |> mes("address me only as \"queen.\"")
    |> close()
  end

  defp scorn_mockery(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("Mortal simpleton!")
    |> mes("Bah! The mocking of")
    |> mes("a boorish cur is worthless")
    |> mes("to me. I have all the time in")
    |> mes("the world to grind your pride")
    |> mes("to dust beneath my heels.")
    |> close()
  end

  defp urge_drastic_measures(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("Hm. If my beloved is")
    |> mes("acting stubborn or refuses")
    |> mes("to listen, feel free to take")
    |> mes("drastic measures. Just think")
    |> mes("of what I would do in your")
    |> mes("place. Ohohohohoho~!")
    |> close()
  end

  defp offer_contract(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("Ooh, you're back.")
    |> mes("Phendark is certainly")
    |> mes("back to his old self again,")
    |> mes("thanks to your efforts, human.")
    |> mes("Yes, his anger, his courage")
    |> mes("and passion are all restored~")
    |> next()
    |> mes("[Zealotus]")
    |> mes("As I promised, I shall")
    |> mes("grant you a share of my")
    |> mes("power. However, I will need")
    |> mes("some items to form this minor")
    |> mes("contract between you and me.")
    |> next()
    |> list_contract_items()
    |> set_char_var(:ZLMASKQ, 7)
    |> close()
  end

  defp list_contract_items(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("I will need")
    |> mes("^3131FF1 Cat's Eye^000000,")
    |> mes("^3131FF1 Forbidden Red Candle^000000 and")
    |> mes("^3131FF30 Worn-Out Magic Scrolls^000000.")
    |> mes("Then, I can grant you a measure")
    |> mes("of my power as I've promised.")
  end

  defp review_contract_items(ctx) do
    if carrying_contract_items?(ctx),
      do: begin_contract(ctx),
      else: ctx |> list_contract_items() |> close()
  end

  defp carrying_contract_items?(ctx) do
    count_item(ctx, 7263) > 0 and count_item(ctx, 660) > 0 and count_item(ctx, 7099) >= 30
  end

  defp begin_contract(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Zealotus]")
      |> mes("I see that you have")
      |> mes("brought what I need to")
      |> mes("complete the contract")
      |> mes("between you and me,")
      |> mes("human. Let's begin...")
      |> next()
      |> mes("^3355FFZealotus takes the red")
      |> mes("candle you've given her and")
      |> mes("drips the wax into her open")
      |> mes("palm. The Cat's Eye begins")
      |> mes("to glow with an eerie light.^000000")
      |> next()
      |> mes("[Zealotus]")
      |> mes("Now, place your index")
      |> mes("finger into my palm so")
      |> mes("that we may complete the")
      |> mes("final step of this contract...")
      |> next()
      |> select(["Don't complete the contract.", "Complete the contract."])

    case choice do
      1 -> question_hesitation(ctx)
      2 -> seal_contract(ctx)
      _ -> ctx
    end
  end

  defp question_hesitation(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("Hm? What are you")
    |> mes("afraid of? This is a")
    |> mes("minor contract, so")
    |> mes("you are not selling me")
    |> mes("your soul, or anything")
    |> mes("else for that matter.")
    |> close()
  end

  defp seal_contract(ctx) do
    name = char_name(ctx, 0)

    ctx
    |> mes("[Zealotus]")
    |> mes("I, Zealotus, as ruler")
    |> mes("of this realm, seal this")
    |> mes("eternal contract with this")
    |> mes("Forbidden Red Candle.")
    |> next()
    |> mes("[Zealotus]")
    |> mes("#{name} will")
    |> mes("forever have a share")
    |> mes("in my power. Those that")
    |> mes("bow to me must also bow")
    |> mes("to #{name}. It shall be done.")
    |> specialeffect(:devil)
    |> specialeffect(:poisonhit)
    |> next()
    |> mes("[Zealotus]")
    |> mes("Human, take this")
    |> mes("mask with you as an")
    |> mes("everlasting token of our")
    |> mes("contract. So long as you")
    |> mes("carry this, I will be at your")
    |> mes("side. So says Zealotus!")
    |> delitem(7263, 1)
    |> delitem(660, 1)
    |> delitem(7099, 30)
    |> get_named_item(5121, name)
    |> set_char_var(:ZLMASKQ, 8)
    |> close()
  end

  defp greet_contract_holder(ctx) do
    ctx
    |> mes("[Zealotus]")
    |> mes("Ah, I greet you in")
    |> mes("peace, human. Behold,")
    |> mes("the splendor of our realm!")
    |> mes("Though, I do not blame you")
    |> mes("if you have no interest in")
    |> mes("commanding these Injustices...")
    |> next()
    |> mes("[Zealotus]")
    |> mes("Thanks to your help,")
    |> mes("my Phendark has returned")
    |> mes("to his old, monstrously")
    |> mes("passionate ways. Now I can")
    |> mes("show him the stinging love")
    |> mes("of my whip! Hohohohohoho!")
    |> emotion(:chup)
    |> close()
  end
end
