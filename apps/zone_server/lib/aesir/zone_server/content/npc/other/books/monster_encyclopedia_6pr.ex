defmodule Aesir.ZoneServer.Content.Npc.Other.Books.MonsterEncyclopedia6pr do
  @moduledoc """
  Dungeon Monster Encyclopedia covering Mjolnir Dead Pit, Payon Cave and the Pyramid.

  ## Behavior

  - Readers choose a dungeon, then browse the monsters on each listed floor.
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
        x: 172,
        y: 102,
        dir: 4,
        sprite: 111,
        name: "Monster Encyclopedia",
        scope: :shared,
        unique_name: "Monster Encyclopedia#6pr"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, dungeon} =
      ctx
      |> mes("^FF0000[Dungeon Monster Encyclopedia]^000000")
      |> mes("This is an Encyclopedia describing")
      |> mes("Monsters living in Dungeons.")
      |> next()
      |> select(["Mjolnir Dead Pit", "Payon Cave", "Pyramid"])

    case dungeon do
      1 -> mjolnir_dead_pit(ctx)
      2 -> payon_cave(ctx)
      3 -> pyramid(ctx)
      _ -> ctx
    end
  end

  defp mjolnir_dead_pit(ctx) do
    {ctx, floor} = select(ctx, ["1F", "2F", "3F", "Cancel"])

    case floor do
      1 -> ctx |> mjolnir_dead_pit_1f() |> mjolnir_dead_pit()
      2 -> ctx |> mjolnir_dead_pit_2f() |> mjolnir_dead_pit()
      3 -> ctx |> mjolnir_dead_pit_3f() |> mjolnir_dead_pit()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp mjolnir_dead_pit_1f(ctx) do
    ctx
    |> mes("^FF0000[Dead Pit 1F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly Wing")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Dead Pit 1F Monsters]^000000")
    |> mes("2. Tarou")
    |> mes("A tiny, little white mouse. Its")
    |> mes("squeaks can be heard in the Dead")
    |> mes("Pit and the Prontera Culvert.")
    |> mes("^0099FFItem Drops^000000: Rat Tail, Animal")
    |> mes("Skin, Feather, Monster's Feed")
    |> next()
    |> mes("^FF0000[Dead Pit 1F Monsters]^000000")
    |> mes("3. Martin")
    |> mes("An adorable mole wearing a safety")
    |> mes("helmet. He's deathly afraid of")
    |> mes("cave-ins and occasionally stops to")
    |> mes("cower in fear.")
    |> mes("^0099FFItem Drops^000000: Mole Whiskers, Mole")
    |> mes("Claw")
    |> next()
    |> mes("^FF0000[Dead Pit 1F Monsters]^000000")
    |> mes("4. Drainliar")
    |> mes("A blood red bat that's much")
    |> mes("stronger than Familiar. It also")
    |> mes("tends to pursue any human it")
    |> mes("finds.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Red Herb")
    |> next()
  end

  defp mjolnir_dead_pit_2f(ctx) do
    ctx
    |> mes("^FF0000[Dead Pit 2F Monsters]^000000")
    |> mes("1. Martin")
    |> mes("An adorable mole wearing a safety")
    |> mes("helmet. He's deathly afraid of")
    |> mes("cave-ins and occasionally stops to")
    |> mes("cower in fear.")
    |> mes("^0099FFItem Drops^000000: Mole Whiskers, Mole")
    |> mes("Claw")
    |> next()
    |> mes("^FF0000[Dead Pit 2F Monsters]^000000")
    |> mes("2. Drainliar")
    |> mes("A blood red bat that's much")
    |> mes("stronger than Familiar. It also")
    |> mes("tends to pursue any human it")
    |> mes("finds.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Red Herb")
    |> next()
    |> mes("^FF0000[Dead Pit 2F Monsters]^000000")
    |> mes("3. Skel Wroker")
    |> mes("A reanimated skeleton of a miner")
    |> mes("that has died, but come back to")
    |> mes("abuse its health insurance policy.")
    |> mes("^0099FFItem Drops^000000: Iron, Lantern")
    |> next()
    |> mes("^FF0000[Dead Pit 2F Monsters]^000000")
    |> mes("4. Myst")
    |> mes("A strange, monster made of mist")
    |> mes("that is attached to a phantom")
    |> mes("window.")
    |> mes("^0099FFItem Drops^000000: Trunk, Gas Mask")
    |> next()
  end

  defp mjolnir_dead_pit_3f(ctx) do
    ctx
    |> mes("^FF0000[Dead Pit 3F Monsters]^000000")
    |> mes("1. Skel Worker")
    |> mes("A reanimated skeleton of a miner")
    |> mes("that has died, but returned to join")
    |> mes("his brothers in the Miner's Union")
    |> mes("Strike.")
    |> mes("^0099FFItem Drops^000000: Iron, Lantern")
    |> next()
    |> mes("^FF0000[Dead Pit 3F Monsters]^000000")
    |> mes("2. Myst")
    |> mes("A strange, monster made of mist")
    |> mes("that is attached to a phantom")
    |> mes("window.")
    |> mes("^0099FFItem Drops^000000: Trunk, Gas Mask")
    |> next()
    |> mes("^FF0000[Dead Pit 3F Monsters]^000000")
    |> mes("3. Evil Druid")
    |> mes("A flamboyantly evil druid. It's")
    |> mes("always using a floating spellbook")
    |> mes("that crackles with energy to cause")
    |> mes("misery to adventurers.")
    |> mes("^0099FFItem Drops^000000: Amulet, White Herb")
    |> next()
  end

  defp payon_cave(ctx) do
    {ctx, floor} = select(ctx, ["1F", "2F", "3F", "4F", "5F", "Cancel"])

    case floor do
      1 -> ctx |> payon_cave_1f() |> payon_cave()
      2 -> ctx |> payon_cave_2f() |> payon_cave()
      3 -> ctx |> payon_cave_3f() |> payon_cave()
      4 -> ctx |> payon_cave_4f() |> payon_cave()
      5 -> ctx |> payon_cave_5f() |> payon_cave()
      6 -> close(ctx)
      _ -> ctx
    end
  end

  defp payon_cave_1f(ctx) do
    ctx
    |> mes("^FF0000[Payon Cave 1F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Batt, Fly Wing,")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 1F Monsters]^000000")
    |> mes("2. Spore")
    |> mes("Mushroom-like monsters that attack")
    |> mes("with mushy headbutts. Usually live")
    |> mes("in forests or dungeons.")
    |> mes("^0099FFItem Drops^000000: Spore, Red Herb, Blue")
    |> mes("Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 1F Monsters]^000000")
    |> mes("3. Zombie")
    |> mes("Bad Case of the Dead which has been")
    |> mes("reborn as a Walking Corpse by Black")
    |> mes("magic. Let's lead it to Nirvana.")
    |> mes("^0099FFItem Drops^000000: Decayed Nail, Sticky")
    |> mes("Mucus, Horrendous Mouth")
    |> next()
  end

  defp payon_cave_2f(ctx) do
    ctx
    |> mes("^FF0000[Payon Cave 2F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly Wing,")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 2F Monsters]^000000")
    |> mes("2. Eggyra")
    |> mes("A weird, robotic egg looking thing")
    |> mes("that waddles when it walks. No one")
    |> mes("knows what these things are made")
    |> mes("out of.")
    |> mes("^0099FFItem Drops^000000: Scell, Sticky Mucus,")
    |> mes("Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 2F Monsters]^000000")
    |> mes("3. Magnolia")
    |> mes("Cute looking creatures that appear")
    |> mes("as large frying pans cooking an")
    |> mes("egg. Ironically, they're not")
    |> mes("morning monsters.")
    |> mes("^0099FFItem Drops^000000: Jellopy, Garlet, Scell")
    |> next()
    |> mes("^FF0000[Payon Cave 2F Monsters]^000000")
    |> mes("4. Soldier Skeleton")
    |> mes("A skeleton soldier that wields two")
    |> mes("swords at once. In life, they")
    |> mes("laughed at him for being obese, but")
    |> mes("now he will have his revenge.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Red Herb")
    |> next()
  end

  defp payon_cave_3f(ctx) do
    ctx
    |> mes("^FF0000[Payon Cave 3F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly Wing,")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 3F Monsters]^000000")
    |> mes("2. Soldier Skeleton")
    |> mes("A double sword wielding skeleton.")
    |> mes("Like all good soldiers, this")
    |> mes("skeleton has a nice, manly cleft in")
    |> mes("its chin.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 3F Monsters]^000000")
    |> mes("3. Munak")
    |> mes("A beautiful zombie that seems to be")
    |> mes("linked to Bongun somehow.")
    |> mes("^0099FFItem Drops^000000: Daenggie, Munak Turban")
    |> next()
    |> mes("^FF0000[Payon Cave 3F Monsters]^000000")
    |> mes("4. Archer Skeleton")
    |> mes("An excellent, Undead bowman.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Fire Arrow")
    |> mes("Red Herb")
    |> next()
  end

  defp payon_cave_4f(ctx) do
    ctx
    |> mes("^FF0000[Payon Cave 4F Monsters]^000000")
    |> mes("1. Soldier Skeleton")
    |> mes("A skeleton wielding two swords at")
    |> mes("the same time> Wear shorts and")
    |> mes("booties, but not socks and")
    |> mes("underwear. A very risque monster.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 4F Monsters]^000000")
    |> mes("2. Archer Skeleton")
    |> mes("Despite not having actual eyes,")
    |> mes("Archer Skeletons have great aim.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Fire Arrow,")
    |> mes("Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 4F Monsters]^000000")
    |> mes("3. Sohee")
    |> mes("A female Ghost that harbours a deep")
    |> mes("grudge. Although she is usually")
    |> mes("crying, she can become fierce upon")
    |> mes("encountering the living.")
    |> mes("^0099FFItem Drops^000000: Black Hair, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 4F Monsters]^000000")
    |> mes("4. Horong")
    |> mes("An eerie-looking, violent fireball.")
    |> mes("It's useless to use hiding skills")
    |> mes("near this vengeful spirit.")
    |> mes("^0099FFItem Drops^000000: Stone Heart, Zargon,")
    |> mes("Fire Arrow")
    |> next()
  end

  defp payon_cave_5f(ctx) do
    ctx
    |> mes("^FF0000[Payon Cave 5F Monsters]^000000")
    |> mes("1. Soldier Skeleton")
    |> mes("A skeleton soldier that wields two")
    |> mes("swords at once. He might have")
    |> mes("fought for justice at one time, but")
    |> mes("now he's one of the undead!")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 5F Monsters]^000000")
    |> mes("2. Archer Skeleton")
    |> mes("Despite not having actualy eyes,")
    |> mes("Archer Skeletons have great aim.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Fire Arrow,")
    |> mes("Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 5F Monsters]^000000")
    |> mes("3. Sohee")
    |> mes("A female Ghost that harbours a deep")
    |> mes("grudge. Although she is usually")
    |> mes("crying, she can become fierce upon")
    |> mes("encountering the living.")
    |> mes("^0099FFItem Drops^000000: Black Hair, Red Herb")
    |> next()
    |> mes("^FF0000[Payon Cave 5F Monsters]^000000")
    |> mes("4. Horong")
    |> mes("An eerie-looking, violent fireball.")
    |> mes("It's useless to use hiding skills")
    |> mes("near this vengeful spirit.")
    |> mes("^0099FFItem Drops^000000: Stone Heart, Zargon,")
    |> mes("Fire Arrow")
    |> next()
    |> mes("^FF0000[Payon Cave 5F Monsters]^000000")
    |> mes("5. Moonlight Flower")
    |> mes("A wild Girl that command the 9 Tail")
    |> mes("Foxes. She carries around a staff")
    |> mes("topped with a Bell.")
    |> mes("^0099FFItem Drops^000000: 9 Tails, White Herb")
    |> mes("Topaz, Elunium")
    |> next()
  end

  defp pyramid(ctx) do
    {ctx, floor} = select(ctx, ["1F", "2F", "3F", "4F", "5F", "6F", "Cancel"])

    case floor do
      1 -> ctx |> pyramid_1f() |> pyramid()
      2 -> ctx |> pyramid_2f() |> pyramid()
      3 -> ctx |> pyramid_3f() |> pyramid()
      4 -> ctx |> pyramid_4f() |> pyramid()
      5 -> ctx |> pyramid_5f() |> pyramid()
      6 -> ctx |> pyramid_6f() |> pyramid()
      7 -> close(ctx)
      _ -> ctx
    end
  end

  defp pyramid_1f(ctx) do
    ctx
    |> mes("^FF0000[Pyramid 1F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly Wing,")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Pyramid 1F Monsters]^000000")
    |> mes("2. Spore")
    |> mes("Giant sized mushroom-like monsters")
    |> mes("that might taste good on giant")
    |> mes("sized pizza. Usually live in")
    |> mes("forests or dungeons.")
    |> mes("^0099FFItem Drops^000000: Spore, Red Herb, Blue")
    |> mes("Herb")
    |> next()
    |> mes("^FF0000[Pyramid 1F Monsters]^000000")
    |> mes("3. Poporing")
    |> mes("A light green Poring with the")
    |> mes("Poison property. It's much stronger")
    |> mes("than Poring, but still moves by")
    |> mes("means of bouncing.")
    |> mes("^0099FFItem Drops^000000: Sticky Mucus, Garlet,")
    |> mes("Green Herb")
    |> next()
  end

  defp pyramid_2f(ctx) do
    ctx
    |> mes("^FF0000[Pyramid 2F Monsters]^000000")
    |> mes("1. Poporing")
    |> mes("A light green Poring with the")
    |> mes("Poison property. It's much stronger")
    |> mes("than Poring, but still moves by")
    |> mes("means of bouncing.")
    |> mes("^0099FFItem Drops^000000: Sticky Mucus,")
    |> mes("Garlet, Green Herb")
    |> next()
    |> mes("^FF0000[Pyramid 2F Monsters]^000000")
    |> mes("2. Drainliar")
    |> mes("A blood red bat that's much")
    |> mes("stronger than Familiar. It also")
    |> mes("tends to pursue any human it")
    |> mes("finds.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Red Herb")
    |> next()
    |> mes("^FF0000[Pyramid 2F Monsters]^000000")
    |> mes("3. Soldier Skeleton")
    |> mes("A skeleton soldier that wields two")
    |> mes("swords at once. Doesn't have much")
    |> mes("to do, other than attack passerby.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Red Herb")
    |> next()
    |> mes("^FF0000[Pyramid 2F Monsters]^000000")
    |> mes("4. Archer Skeleton")
    |> mes("Despite not having actual eyes,")
    |> mes("Archer Skeletons have great aim.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Fire Arrow,")
    |> mes("Red Herb")
    |> next()
  end

  defp pyramid_3f(ctx) do
    ctx
    |> mes("^FF0000[Pyramid 3F Monsters]^000000")
    |> mes("1. Drainliar")
    |> mes("A blood red bat that's much")
    |> mes("stronger than Familiar. It also")
    |> mes("tends to pursue any human it")
    |> mes("finds.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Red Herb")
    |> next()
    |> mes("^FF0000[Pyramid 3F Monsters]^000000")
    |> mes("2. Soldier Skeleton")
    |> mes("A skeleton soldier that wields two")
    |> mes("swords at once. Surprisingly quick")
    |> mes("for an Undead monster.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Red Herb")
    |> next()
    |> mes("^FF0000[Pyramid 3F Monsters]^000000")
    |> mes("3. Archer Skeleton")
    |> mes("Despite not having actual eyes,")
    |> mes("Archer Skeletons have great aim.")
    |> mes("^0099FFItem Drops^000000: Skel-Bone, Fire Arrow,")
    |> mes("Red Herb")
    |> next()
    |> mes("^FF0000[Pyramid 3F Monsters]^000000")
    |> mes("4. Mummy")
    |> mes("A walking corpse covered with")
    |> mes("bandages. It probably used to be")
    |> mes("beautiful once.")
    |> mes("^0099FFItem Drops^000000: Rotten Bandage")
    |> next()
    |> mes("^FF0000[Pyramid 3F Monsters]^000000")
    |> mes("5. Verit")
    |> mes("A mummified dog that will pick up")
    |> mes("anything dropped to the ground.")
    |> mes("Although it's a zombie, it seems")
    |> mes("happy to be alive again.")
    |> mes("^0099FFItem Drops^000000: Immortal Herat, Zargon")
    |> mes("Rotten Bandage")
    |> next()
  end

  defp pyramid_4f(ctx) do
    ctx
    |> mes("^FF0000[Pyramid 4F Monsters]^000000")
    |> mes("1. Mummy")
    |> mes("A walking corpse covered with")
    |> mes("bandages. It probably used to be")
    |> mes("beautiful once.")
    |> mes("^0099FFItem Drops^000000: Rotten Bandage")
    |> next()
    |> mes("^FF0000[Pyramid 4F Monsters]^000000")
    |> mes("2. Verit")
    |> mes("A mummified dog that will pick up")
    |> mes("anything dropped to the ground.")
    |> mes("Although it's a zombie, it seems")
    |> mes("happy to be alive again.")
    |> mes("^0099FFItem Drops^000000: Immortal Heart, Zargon,")
    |> mes("Rotten Bandage")
    |> next()
    |> mes("^FF0000[Pyramid 4F Monsters]^000000")
    |> mes("3. Ghoul")
    |> mes("Similar to a Zombie, but Ghouls are")
    |> mes("green and much stronger. Its")
    |> mes("retching is offensive in more ways")
    |> mes("than one.")
    |> mes("^0099FFItem Drops^000000: Horrendous Mouth")
    |> next()
    |> mes("^FF0000[Pyramid 4F Monsters]^000000")
    |> mes("4. Isis")
    |> mes("A monster that is half serpent and")
    |> mes("half woman, as well as one of")
    |> mes("Osiris' trusted champions.")
    |> mes("^0099FFItem Drops^000000: Scale Skin, Shining")
    |> mes("Scale")
    |> next()
  end

  defp pyramid_5f(ctx) do
    ctx
    |> mes("^FF0000[Pyramid 5F Monsters]^000000")
    |> mes("1. Mummy")
    |> mes("A walking corpse covered with")
    |> mes("bandages. It probably used to be")
    |> mes("beautiful once.")
    |> mes("^0099FFItem Drops^000000: Rotten Bandage")
    |> next()
    |> mes("^FF0000[Pyramid 5F Monsters]^000000")
    |> mes("2. Ghoul")
    |> mes("Similar to a Zombie, but Ghouls are")
    |> mes("green and much stronger. Its")
    |> mes("retching is offensive in more ways")
    |> mes("than one.")
    |> mes("^0099FFItem Drops^000000: Horrendous Mouth")
    |> next()
    |> mes("^FF0000[Pyramid 5F Monsters]^000000")
    |> mes("3. Isis")
    |> mes("A monster that is half serpent and")
    |> mes("half woman, as well as one of")
    |> mes("Osiris' trusted champions.")
    |> mes("^0099FFItem Drops^000000: Scale Skin, Shining")
    |> mes("Scale")
    |> next()
  end

  defp pyramid_6f(ctx) do
    ctx
    |> mes("^FF0000[Pyramid 6F Monsters]^000000")
    |> mes("1. Mummy")
    |> mes("A walking corpse covered with")
    |> mes("bandages. It probably used to be")
    |> mes("beautiful once.")
    |> mes("^0099FFItem Drops^000000: Rotten Bandage")
    |> next()
    |> mes("^FF0000[Pyramid 6F Monsters]^000000")
    |> mes("2. Verit")
    |> mes("A mummified dog that will pick up")
    |> mes("anything dropped to the ground.")
    |> mes("Although it's a zombie, it seems")
    |> mes("happy to be alive again.")
    |> mes("^0099FFItem Drops^000000: Immortal Heart, Zargon,")
    |> mes("Rotten Bandage")
    |> next()
    |> mes("^FF0000[Pyramid 6F Monsters]^000000")
    |> mes("3. Ghoul")
    |> mes("Similar to a Zombie, but Ghouls are")
    |> mes("green and much stronger. Its")
    |> mes("retching is offensive in more ways")
    |> mes("than one.")
    |> mes("^0099FFItem Drops^000000: Horrendous Mouth")
    |> next()
    |> mes("^FF0000[Pyramid 6F Monsters]^000000")
    |> mes("4. Isis")
    |> mes("A monster that is half serpent and")
    |> mes("half woman, as well as one of")
    |> mes("Osiris' trusted champions.")
    |> mes("^0099FFItem Drops^000000: Scale Skin, Shining")
    |> mes("Scale")
    |> next()
    |> mes("^FF0000[Pyramid 6F Monsters]^000000")
    |> mes("5. Osiris")
    |> mes("The indisputable King of Mummies.")
    |> mes("He wears a crown and rotting")
    |> mes("bandages that are decidedly royal")
    |> mes("purple colour.")
    |> mes("^0099FFItem Drops^000000: Memento, Rotten")
    |> mes("Bandage, Hand of God, Elunium")
    |> next()
  end
end
