defmodule Aesir.ZoneServer.Content.Npc.Other.Books.MonsterEncyclopedia4pr do
  @moduledoc """
  Dungeon Monster Encyclopedia covering Ant Hell, Geffen Tower and the Sphinx.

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
        y: 96,
        dir: 4,
        sprite: 111,
        name: "Monster Encyclopedia",
        scope: :shared,
        unique_name: "Monster Encyclopedia#4pr"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, dungeon} =
      ctx
      |> mes("^FF0000[Dungeon Monster Encyclopedia]^000000")
      |> mes("This is an Encyclopedia describing")
      |> mes("monsters living in Dungeons.")
      |> next()
      |> select(["Ant Hell", "Geffen Tower", "Sphinx", "Cancel"])

    case dungeon do
      1 -> ant_hell(ctx)
      2 -> geffen_tower(ctx)
      3 -> sphinx(ctx)
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp ant_hell(ctx) do
    {ctx, floor} = select(ctx, ["1F", "2F", "Cancel"])

    case floor do
      1 -> ctx |> ant_hell_1f() |> ant_hell()
      2 -> ctx |> ant_hell_2f() |> ant_hell()
      3 -> close(ctx)
      _ -> ctx
    end
  end

  defp ant_hell_1f(ctx) do
    ctx
    |> mes("^FF0000[Ant Hell 1F Monsters]^000000")
    |> mes("1. Ant Egg")
    |> mes("Merely an Ant Egg. It can't hurt")
    |> mes("you.")
    |> mes("^0099FFItem Drops^000000: Shell, Jellopy, Sticky")
    |> mes("Mucus, Empty Bottle")
    |> next()
    |> mes("^FF0000[Ant Hell 1F Monsters]^000000")
    |> mes("2. Andre")
    |> mes("A diligent worker ant that lives")
    |> mes("for the sake of the colony. Look")
    |> mes("out though, hit one and you'll")
    |> mes("fight them all.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Ant Hell 1F Monsters]^000000")
    |> mes("3. Piere")
    |> mes("A green worker ant that works just")
    |> mes("as diligently as Andre.")
    |> mes("^0099FFItem Drops^000000: Worm")
    |> mes("Peeling, Garlet, Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Ant Hell 1F Monsters]^000000")
    |> mes("4. Deniro")
    |> mes("The red worker ant, and is")
    |> mes("faster than Pieres and Deniros.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Ant Hell 1F Monsters]^000000")
    |> mes("5. Vitata")
    |> mes("Worker ants that are plump with")
    |> mes("honey... So plump, they won't pick")
    |> mes("up anything.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Scell")
    |> mes("Honey")
    |> next()
    |> mes("^FF0000[Ant Hell 1F Monsters]^000000")
    |> mes("6. Giearth")
    |> mes("An elderly pixie that wanders caves")
    |> mes("to gather ores. When he dies, he")
    |> mes("plans to leave the world his")
    |> mes("beautiful moustache.")
    |> mes("^0099FFItem Drops^000000: Old Pixie's Moustache")
    |> next()
  end

  defp ant_hell_2f(ctx) do
    ctx
    |> mes("^FF0000[Ant Hell 2F Monsters]^000000")
    |> mes("1. Ant Egg")
    |> mes("Ant eggs incapable of attacking, or")
    |> mes("even feeling pain.")
    |> mes("^0099FFItem Drops^000000: Shell, Jellopy, Sticky")
    |> mes("Mucus, Empty Bottle")
    |> next()
    |> mes("^FF0000[Ant Hell 2F Monsters]^000000")
    |> mes("2. Andre")
    |> mes("A yellow worker ant that may be the")
    |> mes("slowest of its race, aside from")
    |> mes("Vitata.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Ant Hell 2F Monsters]^000000")
    |> mes("3. Piere")
    |> mes("A green worker and obviously")
    |> mes("hailing from France.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Ant Hell 2F Monsters]^000000")
    |> mes("4. Deniro")
    |> mes("The speediest of the worker ants")
    |> mes("that comes in a flashy red colour.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Ant Hell 2F Monsters]^000000")
    |> mes("5. Vitata")
    |> mes("Worker ants in charge of storing")
    |> mes("honey inside their bellies.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Scell,")
    |> mes("Honey")
    |> next()
    |> mes("^FF0000[Ant Hell 2F Monsters]^000000")
    |> mes("6. Giearth")
    |> mes("An elderly pixie that wanders caves")
    |> mes("to gather ores. Almost a dwarf, but")
    |> mes("not quite.")
    |> mes("^0099FFItem Drops^000000: Old Pixie's Moustache")
    |> next()
    |> mes("^FF0000[Ant Hell 2F Monsters]^000000")
    |> mes("7. Phreeoni")
    |> mes("An extremely strong bastard that is")
    |> mes("forty percent tongue.")
    |> mes("^0099FFItem Drops^000000: Tongue, Ant Jaw")
    |> next()
  end

  defp geffen_tower(ctx) do
    {ctx, floor} = select(ctx, ["1F", "2F", "3F", "4F", "Cancel"])

    case floor do
      1 -> ctx |> geffen_tower_1f() |> geffen_tower()
      2 -> ctx |> geffen_tower_2f() |> geffen_tower()
      3 -> ctx |> geffen_tower_3f() |> geffen_tower()
      4 -> ctx |> geffen_tower_4f() |> geffen_tower()
      5 -> close(ctx)
      _ -> ctx
    end
  end

  defp geffen_tower_1f(ctx) do
    ctx
    |> mes("^FF0000[Geffen Dungeon 1F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly Wing,")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 1F Monsters]^000000")
    |> mes("2. Poporing")
    |> mes("A light green Poring with the")
    |> mes("Poison property. It's much stronger")
    |> mes("than Poring, but still moves by")
    |> mes("means of bouncing.")
    |> mes("^0099FFItem Drops^000000: Sticky Mucus, Garlet")
    |> mes("Green Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 1F Monsters]^000000")
    |> mes("3. Dustiness")
    |> mes("This flying monster has a high")
    |> mes("dodge rate, so if you have low")
    |> mes("attack accuracy, you may want to")
    |> mes("leave it alone.")
    |> mes("^0099FFItem Drops^000000: Moth Dust, Moth Wing,")
    |> mes("Insect Feeler, Red Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 1F Monsters]^000000")
    |> mes("4. Poison Spore")
    |> mes("A black capped mushroom. It attacks")
    |> mes("adventurers in fear of being eaten,")
    |> mes("despite being poisonous and not")
    |> mes("delicious.")
    |> mes("^0099FFItem Drops^000000: Spore, Green Herb")
    |> next()
  end

  defp geffen_tower_2f(ctx) do
    ctx
    |> mes("^FF0000[Geffen Dungeon 2F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly Wing,")
    |> mes("Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 2F Monsters]^000000")
    |> mes("2. Dustiness")
    |> mes("This flying monster has a high")
    |> mes("dodge rate, so if you have low")
    |> mes("attack accuracy, you may want to")
    |> mes("leave it alone.")
    |> mes("^0099FFItem Drops^000000: Moth Dust, Moth Wing,")
    |> mes("Insect Feeler, Red Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 2F Monsters]^000000")
    |> mes("3. Poison Spore")
    |> mes("A black capped mushroom. It attacks")
    |> mes("adventurers in fear of being eaten,")
    |> mes("despite being poisonous and not")
    |> mes("delicious.")
    |> mes("^0099FFItem Drops^000000: Spore, Green Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 2F Monsters]^000000")
    |> mes("4. Argos")
    |> mes("A monstrous spider that will attack")
    |> mes("adventurers on sight. It's too big")
    |> mes("for adventurers to squish with")
    |> mes("their feet.")
    |> mes("^0099FFItem Drops^000000: Cobweb, Scell, Bug Leg,")
    |> mes("Green Herb, Yellow Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 2F Monsters]^000000")
    |> mes("5. Whisper")
    |> mes("A piece of living fabric that gives")
    |> mes("off spooky vibes. Sometimes, it")
    |> mes("likes to turn invisible...")
    |> mes("^0099FFItem Drops^000000: Fabric")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 2F Monsters]^000000")
    |> mes("6. Jakk")
    |> mes("A spooky, Pumpkin-headed monster")
    |> mes("that dresses in a slick formal")
    |> mes("suit. It's been known to invade")
    |> mes("Prontera on St. Hallow's Even in the")
    |> mes("past.")
    |> mes("^0099FFItem Drops^000000: Jack'o'Pumpkin, Zargon")
    |> next()
  end

  defp geffen_tower_3f(ctx) do
    ctx
    |> mes("^FF0000[Geffen Dungeon 3F Monsters]^000000")
    |> mes("1. Argos")
    |> mes("A monstrous spider that will attack")
    |> mes("adventurers on sight. It's too big")
    |> mes("for adventurers to squish with")
    |> mes("their feet.")
    |> mes("^0099FFItem Drops^000000: Cobweb, Scell, Bug Leg,")
    |> mes("Green Herb, Yellow Herb")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 3F Monsters]^000000")
    |> mes("2. Whisper")
    |> mes("A piece of living fabric that gives")
    |> mes("off spooky vibes. Sometimes, it")
    |> mes("likes to turn invisible...")
    |> mes("^0099FFItem Drops^000000: Fabric")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 3F Monsters]^000000")
    |> mes("3. Jakk")
    |> mes("A spooky, Pumpkin-headed monster")
    |> mes("that dresses in a slick formal")
    |> mes("suit. It's been known to invade")
    |> mes("Prontera on St. Hallow's Even in the")
    |> mes("past.")
    |> mes("^0099FFItem Drops^000000: Jack'o'Pumpkin, Zargon")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 3F Monsters]^000000")
    |> mes("4. Myst")
    |> mes("A strange, monster made of mist")
    |> mes("that is attached to a phantom")
    |> mes("window.")
    |> mes("^0099FFItem Drops^000000: Trunk, Gas Mask")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 3F Monsters]^000000")
    |> mes("5. Marionette")
    |> mes("A monster reborn as a cursed doll")
    |> mes("that is bound to strings attached")
    |> mes("to wooden sticks.")
    |> mes("^0099FFItem Drops^000000: Golden Hair, Trunk")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 3F Monsters]^000000")
    |> mes("6. Bathory")
    |> mes("A wart-nosed Witch wearing bunny")
    |> mes("boxers that will attack anything")
    |> mes("prettier than her. In other words,")
    |> mes("she attacks everyone.")
    |> mes("^0099FFItem Drops^000000: With Starsand")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 3F Monsters]^000000")
    |> mes("7. Nightmare")
    |> mes("A ghostly horse that radiates a")
    |> mes("violet aura of evil.")
    |> mes("^0099FFItem Drops^000000: Horseshoe, Blue Herb")
    |> next()
  end

  defp geffen_tower_4f(ctx) do
    ctx
    |> mes("^FF0000[Geffen Dungeon 4F Monsters]^000000")
    |> mes("1. Myst")
    |> mes("A strange, monster made of mist")
    |> mes("that is attached to a phantom")
    |> mes("window.")
    |> mes("^0099FFItem Drops^000000: Trunk, Gas Mask")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 4F Monsters]^000000")
    |> mes("2. Deviruchi")
    |> mes("A minature demon that repeatedly")
    |> mes("stabs humans with its pitchfork.")
    |> mes("It's cute, but nonetheless a true")
    |> mes("fiend of darkness.")
    |> mes("^0099FFItem Drops^000000: Little Evil Horn,")
    |> mes("Little Evil Wing, Zargon")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 4F Monsters]^000000")
    |> mes("3. Raydric")
    |> mes("The soul of a castle guard bound to")
    |> mes("a living suit of armour through a")
    |> mes("curse.")
    |> mes("^0099FFItem Drops^000000: Elunium, Chivalry")
    |> mes("Emblem")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 4F Monsters]^000000")
    |> mes("4. Joker")
    |> mes("A large, enchanted playing card. If")
    |> mes("you don't have good attack")
    |> mes("accuracy, the stakes are against")
    |> mes("you when fighting Joker.")
    |> mes("^0099FFItem Drops^000000: High Heels")
    |> next()
    |> mes("^FF0000[Geffen Dungeon 4F Monsters]^000000")
    |> mes("5. Doppelganger")
    |> mes("A ghostly double of a Swordman.")
    |> mes("Perhaps the coolest and baddest")
    |> mes("monster in all of Rune-Midgarts.")
    |> mes("^0099FFItem Drops^000000: Spiky Band, Blue")
    |> mes("Potion, Cursed Ruby, Ruby")
    |> next()
  end

  defp sphinx(ctx) do
    {ctx, floor} = select(ctx, ["1F", "2F", "3F", "4F", "5F", "Cancel"])

    case floor do
      1 -> ctx |> sphinx_1f() |> sphinx()
      2 -> ctx |> sphinx_2f() |> sphinx()
      3 -> ctx |> sphinx_3f() |> sphinx()
      4 -> ctx |> sphinx_4f() |> sphinx()
      5 -> ctx |> sphinx_5f() |> sphinx()
      6 -> close(ctx)
      _ -> ctx
    end
  end

  defp sphinx_1f(ctx) do
    ctx
    |> mes("^FF0000[Sphinx 1F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly")
    |> mes("Wing, Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Sphinx 1F Monsters]^000000")
    |> mes("2. Snake")
    |> mes("Green snake that lives in the")
    |> mes("forests and deserts. They're not")
    |> mes("poisonous, but their bites still")
    |> mes("hurt.")
    |> mes("^0099FFItem Drops^000000: Snake Scale, Red Herb")
    |> next()
    |> mes("^FF0000[Sphinx 1F Monsters]^000000")
    |> mes("3. Zerom")
    |> mes("An undead slave. Sadly, not even")
    |> mes("death will bring peace to the")
    |> mes("abusive hours of labour Zerom")
    |> mes("suffers for his Pharaoh.")
    |> mes("^0099FFItem Drops^000000: Panties")
    |> next()
    |> mes("^FF0000[Sphinx 1F Monsters]^000000")
    |> mes("4. Matyr")
    |> mes("A hound saturated with evil. It's")
    |> mes("always sleeping, but springs to")
    |> mes("action after smelling an")
    |> mes("adventurer.")
    |> mes("^0099FFItem Drops^000000: Monster's Feed,")
    |> mes("Animal Skin")
    |> next()
    |> mes("^FF0000[Sphinx 1F Monsters]^000000")
    |> mes("5. Requieum")
    |> mes("An ancient slave that carries a")
    |> mes("heavy coffin on its back. Weary")
    |> mes("from its labour, Requiem simply")
    |> mes("collapses, hoping the coffin will")
    |> mes("hit its mark, when attacking.")
    |> mes("^0099FFItem Drops^000000: Old Blue Box")
    |> next()
  end

  defp sphinx_2f(ctx) do
    ctx
    |> mes("^FF0000[Sphinx 2F Monsters]^000000")
    |> mes("1. Familiar")
    |> mes("A gray bat that's not very strong,")
    |> mes("but really annoying because it")
    |> mes("attacks very fast and relentlessly")
    |> mes("pursues passerby.")
    |> mes("^0099FFItem Drops^000000: Tooth of Bat, Fly")
    |> mes("Wing, Grape, Red Herb")
    |> next()
    |> mes("^FF0000[Sphinx 2F Monsters]^000000")
    |> mes("2. Matyr")
    |> mes("A hound saturated with evil. It's")
    |> mes("always sleeping, but springs to")
    |> mes("action after smelling an")
    |> mes("adventurer.")
    |> mes("^0099FFItem Drops^000000: Monster's Feed,")
    |> mes("Animal Skin")
    |> next()
    |> mes("^FF0000[Sphinx 2F Monsters]^000000")
    |> mes("3. Requiem")
    |> mes("An ancient slave that carries a")
    |> mes("heavy coffin on its back. Weary")
    |> mes("from its labour, Requiem simply")
    |> mes("collapses, hoping the coffin will")
    |> mes("hit its mark, when attacking.")
    |> mes("^0099FFItem Drops^000000: Old Blue Box")
    |> next()
    |> mes("^FF0000[Sphinx 2F Monsters]^000000")
    |> mes("4. Whisper")
    |> mes("A piece of living fabric that gives")
    |> mes("off spooky vibes. Sometimes, it")
    |> mes("likes to turn invisible...")
    |> mes("^0099FFItem Drops^000000: Fabric")
    |> next()
  end

  defp sphinx_3f(ctx) do
    ctx
    |> mes("^FF0000[Sphinx 3F Monsters]^000000")
    |> mes("1. Matyr")
    |> mes("A hound saturated with evil. It's")
    |> mes("always sleeping, but springs to")
    |> mes("action after smelling an")
    |> mes("adventurer.")
    |> mes("^0099FFItem Drops^000000: Monster's Feed,")
    |> mes("Animal Skin")
    |> next()
    |> mes("^FF0000[Sphinx 3F Monsters]^000000")
    |> mes("2. Whisper")
    |> mes("A piece of living fabric that gives")
    |> mes("off spooky vibes. Sometimes, it")
    |> mes("likes to turn invisible...")
    |> mes("^0099FFItem Drops^000000: Fabric")
    |> next()
    |> mes("^FF0000[Sphinx 3F Monsters]^000000")
    |> mes("3. Marduk")
    |> mes("A gangly wizard of darkness. Look")
    |> mes("out, it knows magic!")
    |> mes("^0099FFItem Drops^000000: Flame Heart")
    |> next()
  end

  defp sphinx_4f(ctx) do
    ctx
    |> mes("^FF0000[Sphinx 4F Monsters]^000000")
    |> mes("1. Whisper")
    |> mes("A piece of living fabric that gives")
    |> mes("off spooky vibes. Sometimes, it")
    |> mes("likes to turn invisible...")
    |> mes("^0099FFItem Drops^000000: Fabric")
    |> next()
    |> mes("^FF0000[Sphinx 4F Monsters]^000000")
    |> mes("2. Marduk")
    |> mes("A gangly wizard of darkness. Look")
    |> mes("out, it knows magic!")
    |> mes("^0099FFItem Drops^000000: Flame Heart")
    |> next()
    |> mes("^FF0000[Sphinx 4F Monsters]^000000")
    |> mes("3. Medusa")
    |> mes("Monster with hair composed of")
    |> mes("snakes. It is rumoured to turn")
    |> mes("people into stone if they look into")
    |> mes("her eyes.")
    |> mes("^0099FFItem Drops^000000: Dead Medusa, Horrendous")
    |> mes("Snake, White Herb")
    |> next()
  end

  defp sphinx_5f(ctx) do
    ctx
    |> mes("^FF0000[Sphinx 5F Monsters]^000000")
    |> mes("1. Whisper")
    |> mes("A piece of living fabric that gives")
    |> mes("off spooky vibes. Sometimes, it")
    |> mes("likes to turn invisible...")
    |> mes("^0099FFItem Drops^000000: Fabric")
    |> next()
    |> mes("^FF0000[Sphinx 5F Monsters]^000000")
    |> mes("2. Marduk")
    |> mes("A gangly wizard of darkness. Look")
    |> mes("out, it knows magic!")
    |> mes("^0099FFItem Drops^000000: Flame Heart")
    |> next()
    |> mes("^FF0000[Sphinx 5F Monsters]^000000")
    |> mes("3. Medusa")
    |> mes("Monster with hair composed of")
    |> mes("snakes. It is rumoured to turn")
    |> mes("people into stone if they look into")
    |> mes("her eyes.")
    |> mes("^0099FFItem Drops^000000: Dead Medusa, Horrendous")
    |> mes("Snake, White Herb")
    |> next()
  end
end
