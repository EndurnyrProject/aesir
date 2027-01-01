defmodule Aesir.ZoneServer.Content.Npc.Other.Books.MonsterEncyclopedia3pr do
  @moduledoc """
  Monster Encyclopedia covering Dark, Poison and Undead monsters.

  ## Behavior

  - Readers choose a property, then browse entries by monster size.
  - After each section, readers can pick another or close the book.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/books.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_in",
        x: 161,
        y: 50,
        dir: 4,
        sprite: 111,
        name: "Monster Encyclopedia",
        scope: :shared,
        unique_name: "Monster Encyclopedia#3pr"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, property} =
      ctx
      |> mes("^FF0000[Monster Encyclopedia]^000000")
      |> mes("This is a Monster Encyclopedia")
      |> mes("containing information on Dark,")
      |> mes("Poison and Undead monsters.")
      |> next()
      |> select([
        "Dark Property Monsters",
        "Poison Property Monsters",
        "Undead Property Monsters",
        "Cancel"
      ])

    case property do
      1 -> dark(ctx)
      2 -> poison(ctx)
      3 -> undead(ctx)
      4 -> close(ctx)
      _ -> ctx
    end
  end

  @sizes ["Small Sized Monsters", "Medium Sized Monsters", "Great Sized Monsters", "Cancel"]

  defp dark(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_dark() |> dark()
      2 -> ctx |> medium_dark() |> dark()
      3 -> ctx |> great_dark() |> dark()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_dark(ctx) do
    ctx
    |> mes("^FF0000[Vol. 19: Small Dark Monsters]^000000")
    |> mes("1. Thief Bug Egg")
    |> mes("A filthy egg from a filthy Thief")
    |> mes("Bug. They make horrible omelets.")
    |> mes("^0099FFItem Drops^000000: Chrysalis, Sticky")
    |> mes("Mucus")
    |> next()
    |> mes("^FF0000[Vol. 19: Small Dark Monsters]^000000")
    |> mes("2. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly Wing,")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 19: Small Dark Monsters]^000000")
    |> mes("3. Tarou")
    |> mes("A tiny, little white mouse. Its")
    |> mes("squeaks can be heard in the Dead")
    |> mes("Pit and the Prontera Culvert.")
    |> mes("^0099FFItem Drops^000000: Rat Tail, Animal")
    |> mes("Skin, Feather, Monster's Feed")
    |> next()
    |> mes("^FF0000[Vol. 19: Small Dark Monsters]^000000")
    |> mes("4. Drainliar")
    |> mes("A blood red bat that's much")
    |> mes("stronger than Familiar. It also")
    |> mes("tends to pursue any human it")
    |> mes("finds.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 19: Small Dark Monsters]^000000")
    |> mes("5. Dokkaebi")
    |> mes("A traditional Korean demon with the")
    |> mes("power to generate wealth. Using")
    |> mes("Mammonite is no big deal to them.")
    |> mes("^0099FFItem Drops^000000: Dokkaebi Horn")
    |> next()
    |> mes("^FF0000[Vol. 19: Small Dark Monsters]^000000")
    |> mes("6. Deviruchi")
    |> mes("A miniature demon that repeatedly")
    |> mes("stabs umans with its pitchfork.")
    |> mes("It's cute, but nonetheless a true")
    |> mes("fiend of darkness.")
    |> mes("^0099FFItem Drops^000000: Little Evil Horn,")
    |> mes("Little Evil Wing, Zargon")
    |> next()
  end

  defp medium_dark(ctx) do
    ctx
    |> mes("^FF0000[Vol. 20: Medium Dark Monsters]^000000")
    |> mes("1. Female Thief Bug")
    |> mes("Large, brown insects that are")
    |> mes("gruesome to the eye and disgusting")
    |> mes("to the touch. Notorious for quickly")
    |> mes("grabbing whatever drops to the")
    |> mes("ground.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Red Herb,")
    |> mes("Jellopy, Garlet, Insect Feeler")
    |> next()
    |> mes("^FF0000[Vol. 20: Medium Dark Monsters]^000000")
    |> mes("2. Male Thief Bug")
    |> mes("A large, green insect, the Male")
    |> mes("Thief Bug is considerably powerful.")
    |> mes("They're also very aggressive")
    |> mes("towards humans.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Red Herb,")
    |> mes("Jellopy, Garlet, Insect Feeler,")
    |> mes("Yellow Herb")
    |> next()
    |> mes("^FF0000[Vol. 20: Medium Dark Monsters]^000000")
    |> mes("3. Matyr")
    |> mes("A hound saturated with evil. It's")
    |> mes("always sleeping, but springs to")
    |> mes("action after smelling an")
    |> mes("adventurer.")
    |> mes("^0099FFItem Drops^000000: Monster's Feed,")
    |> mes("Animal Skin")
    |> next()
    |> mes("^FF0000[Vol. 20: Medium Dark Monsters]^000000")
    |> mes("4. Zenorc")
    |> mes("A dishonourable Orc whose body has")
    |> mes("been cursed. They continue their")
    |> mes("shameful ways by looting items that")
    |> mes("have been dropped to the ground.")
    |> mes("^0099FFItem Drops^000000: Zenorc's Fang, Sticky")
    |> mes("Mucus, Yellow Herb")
    |> next()
    |> mes("^FF0000[Vol. 20: Medium Dark Monsters]^000000")
    |> mes("5. Requiem")
    |> mes("An ancient slave that carries a")
    |> mes("heavy coffin on its back. Weary")
    |> mes("from its labour, Requiem simply")
    |> mes("collapses, hoping the coffing will")
    |> mes("hit its mark, when attacking")
    |> mes("^0099FFItem Drops^000000: Old Blue Box")
    |> next()
    |> mes("^FF0000[Vol. 20: Medium Dark Monsters]^000000")
    |> mes("6. Bathory")
    |> mes("A wart-nosed Witch wearing bunny")
    |> mes("boxers that will attack anything")
    |> mes("prettier that her. In other words,")
    |> mes("she attacks everyone.")
    |> mes("^0099FFItem Drops^000000: Witch Starsand")
    |> next()
  end

  defp great_dark(ctx) do
    ctx
    |> mes("^FF0000[Vol. 21: Great Dark Monsters]^000000")
    |> mes("1. Isis")
    |> mes("A monster that is half serpent and")
    |> mes("half woman, as well as one of")
    |> mes("Osiris' trusted champions.")
    |> mes("^0099FFItem Drops^000000: Scale Skin, Shining")
    |> mes("Scale")
    |> next()
    |> mes("^FF0000[Vol. 21: Great Dark Monsters]^000000")
    |> mes("2. Raydric")
    |> mes("The soul of a castle guard bound to")
    |> mes("a living suit of armour through a")
    |> mes("curse.")
    |> mes("^0099FFItem Drops^000000: Elunium, Chivalry")
    |> mes("Emblem")
    |> next()
  end

  defp poison(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_poison() |> poison()
      2 -> ctx |> medium_poison() |> poison()
      3 -> ctx |> great_poison() |> poison()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_poison(ctx) do
    ctx
    |> mes("^FF0000[Vol. 22: Small Poison Monsters]^000000")
    |> mes("^0099FF...^000000")
    |> next()
    |> mes("^FF0000[Vol. 22: Small Posion Monsters]^000000")
    |> mes("^0099FF...^000000")
    |> mes("^0099FF......^000000")
    |> next()
    |> mes("^0099FFThere are^000000")
    |> mes("^0099FFPoring stickers^000000")
    |> mes("^0099FFall over these pages!^000000")
    |> next()
    |> mes("^0099FFIt looks like you'll have to learn^000000")
    |> mes("^0099FFabout small, poisonous monsters all^000000")
    |> mes("^0099FFon your own.^000000")
    |> next()
  end

  defp medium_poison(ctx) do
    ctx
    |> mes("^FF0000[Vol. 23: Medium Posion Monsters]^000000")
    |> mes("1. Poporing")
    |> mes("A light green Poring with the")
    |> mes("Poison property. It's much stronger")
    |> mes("than Poring, but still moves by")
    |> mes("means of bouncing.")
    |> mes("^0099FFItem Drops^000000: Sticky Mucus, Garlet,")
    |> mes("Green Herb")
    |> next()
    |> mes("^FF0000[Vol. 23: Medium Posion Monsters]^000000")
    |> mes("2. Poison Spore")
    |> mes("A black capped mushroom. It attacks")
    |> mes("adventurers in fear of being eaten,")
    |> mes("despite being poisonous and not")
    |> mes("delicious.")
    |> mes("^0099FFItem Drops^000000: Spore, Green Herb")
    |> next()
    |> mes("^FF0000[Vol. 23: Medium Posion Monsters]^000000")
    |> mes("3. Cobold the 2nd")
    |> mes("A small, wolf-like monster that's")
    |> mes("intelligent enough to use weapons.")
    |> mes("Look out, though, he's pretty mean")
    |> mes("for a little guy.")
    |> mes("^0099FFItem Drops^000000: Blue Hair, Zargon,")
    |> mes("Yellow Herb")
    |> next()
    |> mes("^FF0000[Vol. 23: Medium Posion Monsters]^000000")
    |> mes("4. Side Winder")
    |> mes("A dark coloured snake that hates")
    |> mes("people. Be careful, and kill them")
    |> mes("before they can poison you.")
    |> mes("^0099FFItem Drops^000000: Shining Scale, Zargon,")
    |> mes("Poisonous Canine, Snake Scale")
    |> next()
  end

  defp great_poison(ctx) do
    ctx
    |> mes("^FF0000[Vol. 24: Great Poison Monsters]^000000")
    |> mes("1. Argos")
    |> mes("A monstrous spider that will attack")
    |> mes("adventurers on sight. It's too big")
    |> mes("for adventurers to squish with")
    |> mes("their feet.")
    |> mes("^0099FFItem Drops^000000: Cobweb, Scell, Bug Leg,")
    |> mes("Green Herb, Yellow Herb")
    |> next()
    |> mes("^FF0000[Vol. 24: Great Poison Monsters]^000000")
    |> mes("2. Argriope")
    |> mes("A segmented, millipede type monster")
    |> mes("that will attack passerby with")
    |> mes("poison.")
    |> mes("^0099FFItem Drops^000000: Bug Leg, Zargon, Green")
    |> mes("Herb")
    |> next()
    |> mes("^FF0000[Vol. 24: Great Poison Monsters]^000000")
    |> mes("3. Myst")
    |> mes("A strange, monster made of mist")
    |> mes("that is attached to a phantom")
    |> mes("window.")
    |> mes("^0099FFItem Drops^000000: Trunk, Gas Mask")
    |> next()
  end

  defp undead(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_undead() |> undead()
      2 -> ctx |> medium_undead() |> undead()
      3 -> ctx |> great_undead() |> undead()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_undead(ctx) do
    ctx
    |> mes("^FF0000[Vol. 25: Small Undead Monsters]^000000")
    |> mes("^0099FF...^000000")
    |> next()
    |> mes("^FF0000[Vol. 25: Small Undead Monsters]^000000")
    |> mes("^0099FF...^000000")
    |> mes("^0099FF......^000000")
    |> next()
    |> mes("^0099FF...!^000000")
    |> mes("^0099FFSome stupid kid scribbled pictures^000000")
    |> mes("^0099FFall over this chapter! It looks^000000")
    |> mes("^0099FFlike you'll have to learn about^000000")
    |> mes("^0099FFsmall Undead monsters^000000")
    |> mes("^0099FFon your very own.^000000")
    |> next()
  end

  defp medium_undead(ctx) do
    ctx
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("1. Zombie")
    |> mes("An innocent human that has been")
    |> mes("raised from the dead through black")
    |> mes("magic.")
    |> mes("^0099FFItem Drops^000000: Decayed Nail, Sticky")
    |> mes("Mucus, Horrendous Mouth")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("2. Megalodon")
    |> mes("An animated fish skeleton that")
    |> mes("roams the seas. Although it looks")
    |> mes("scary, it's actually benign.")
    |> mes("^0099FFItem Drops^000000: Stinky Scale,")
    |> mes("Skel-Bone")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("3. Orc Zombie")
    |> mes("Orcs that have risen back from the")
    |> mes("dead. The honourable fighting spirit")
    |> mes("of the Orc Warrior never dies!")
    |> mes("^0099FFItem Drops^000000: Orc Claw, Sticky Mucus")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("4. Pirate Skel")
    |> mes("A topless pirate skeleton that")
    |> mes("skips around in purple socks.")
    |> mes("Scourge of the seven seas.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("5. Orc Skeleton")
    |> mes("The skeleton of an Orc that has")
    |> mes("been brought back to life. Even in")
    |> mes("death, Orcs continue to do battle.")
    |> mes("^0099FFItem Drops^000000: Orc's Fang, Green")
    |> mes("Herb")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("6. Soldier Skeleton")
    |> mes("A skeleton soldier that wields two")
    |> mes("swords at once. He must have been a")
    |> mes("badass when he was alive.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("7. Munak")
    |> mes("A beautiful zombie that seems to be")
    |> mes("linked to Bongun somehow.")
    |> mes("^0099FFItem Drops^000000: Daenggie, Munak Turban")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("8. Skel Worker")
    |> mes("A reanimated skeleton of a miner")
    |> mes("that has died without receiving its")
    |> mes("severance pay.")
    |> mes("^0099FFItem Drops^000000: Iron, Lantern")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("9. Archer Skeleton")
    |> mes("Despite not having actual eyes,")
    |> mes("Archer Skeletons have great aim.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Fire Arrow,")
    |> mes("Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("10. Mummy")
    |> mes("A walking corpse covered with")
    |> mes("bandages. It probably used to be")
    |> mes("beautiful once.")
    |> mes("^0099FFItem Drops^000000: Rotten Bandage")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("11. Verit")
    |> mes("A mummified dog that will pick up")
    |> mes("anything dropped to the ground.")
    |> mes("Although it's a zombie, it seems")
    |> mes("happy to be alive again.")
    |> mes("^0099FFItem Drops^000000: Immortal Heart, Zargon")
    |> mes("Rotten Bandage")
    |> next()
    |> mes("^FF0000[Vol. 26: Medium Undead Monsters]^000000")
    |> mes("12. Ghoul")
    |> mes("Similar to a Zombie, but Ghouls are")
    |> mes("green and much stronger. Its")
    |> mes("retching is offensive in more ways")
    |> mes("than one.")
    |> mes("^0099FFItem Drops^000000: Horrendous Mouth")
    |> next()
  end

  defp great_undead(ctx) do
    ctx
    |> mes("^FF0000[Vol. 27: Great Undead Monsters]^000000")
    |> mes("1. Evil Druid")
    |> mes("A flamboyantly evil druid. It's")
    |> mes("always using a floating spellbook")
    |> mes("that crackles with energy to cause")
    |> mes("misery to adventurers")
    |> mes("^0099FFItem Drops^000000: Amulet, White Herb")
    |> next()
  end
end
