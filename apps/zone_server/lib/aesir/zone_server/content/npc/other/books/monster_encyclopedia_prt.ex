defmodule Aesir.ZoneServer.Content.Npc.Other.Books.MonsterEncyclopediaPrt do
  @moduledoc """
  Monster Encyclopedia covering Water, Wind and Ghost monsters.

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
        x: 168,
        y: 56,
        dir: 4,
        sprite: 111,
        name: "Monster Encyclopedia",
        scope: :shared,
        unique_name: "Monster Encyclopedia#prt"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, property} =
      ctx
      |> mes("^FF0000[Monster Encyclopedia]^000000")
      |> mes("This is a Monster Encyclopedia")
      |> mes("containing information on Water,")
      |> mes("Wind and Ghost property monsters.")
      |> next()
      |> select([
        "Water Property Monsters",
        "Wind Property Monsters",
        "Spritual Property Monsters",
        "Cancel"
      ])

    case property do
      1 -> water(ctx)
      2 -> wind(ctx)
      3 -> ghost(ctx)
      4 -> close(ctx)
      _ -> ctx
    end
  end

  @sizes ["Small Sized Monsters", "Medium Sized Monsters", "Great Sized Monsters", "Cancel"]

  defp water(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_water() |> water()
      2 -> ctx |> medium_water() |> water()
      3 -> ctx |> great_water() |> water()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_water(ctx) do
    ctx
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("1. Plankton")
    |> mes("Even though they seem")
    |> mes("insignificantly small, be careful")
    |> mes("not to step on them. Plankton are")
    |> mes("light and can drift on the water.")
    |> mes("^0099FFItem Drops^000000: Single Cell, Garlet,")
    |> mes("Sticky Mucus, Empty Bottle")
    |> next()
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("2. Kukre")
    |> mes("Kukre look better than Thief Bugs")
    |> mes("but basically loot items just the")
    |> mes("same. Luckily, they don't attack")
    |> mes("players in a group.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Monster's Feed, Red Herb, Insect")
    |> mes("Feeler")
    |> next()
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("3. Hydra")
    |> mes("Vegetable Monstesr that live near")
    |> mes("water or in the deep sea that")
    |> mes("attack using tentacles. As a group,")
    |> mes("they're a pain in the ass.")
    |> mes("^0099FFItem Drops^000000: Tentacle, Sticky Mucus,")
    |> mes("Meat.")
    |> next()
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("4. Vadon")
    |> mes("Covered in a thick, protective")
    |> mes("shell, Vadons attack with powerful")
    |> mes("pincers. Although they look like")
    |> mes("crabs, their meat can't be eaten.")
    |> mes("^0099FFItem Drops^000000: Nipper, Garlet, Solid")
    |> mes("Shell, Shell")
    |> next()
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("5. Marina")
    |> mes("Transparent jellyfish that attack")
    |> mes("by stretching their flexible bodies")
    |> mes("in a whip-like fashion. They live")
    |> mes("in cool places near water.")
    |> mes("^0099FFItem Drops^000000: Single Cell, Sticky")
    |> mes("Mucus")
    |> next()
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("6. Cornutus")
    |> mes("Benign monsters that conceal")
    |> mes("themselves in hard, turban shaped")
    |> mes("shells. They try to live as")
    |> mes("peacefully as they can in this")
    |> mes("crazy, crazy world.")
    |> mes("^0099FFItem Drops^000000: Conch, Scell, Solid")
    |> mes("Shell")
    |> next()
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("7. Magnolia")
    |> mes("Cute looking creatures that appear")
    |> mes("as large frying pans cooking an")
    |> mes("egg. They mercilessly spank all")
    |> mes("that oppose them.")
    |> mes("^0099FFItem Drops^000000: Jellopy, Garlet, Scell")
    |> next()
    |> mes("^FF0000[Vol. 1: Small Water Monsters]^000000")
    |> mes("8. Marine Sphere")
    |> mes("Strange, round-shaped monsters that")
    |> mes("pulse with destructive energy.")
    |> mes("Gathering their Detonators may be")
    |> mes("useful for Alchemists.")
    |> mes("^0099FFItem Drops^000000: Tendon, Detonator")
    |> next()
  end

  defp medium_water(ctx) do
    ctx
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("1. Poring")
    |> mes("Small, pink monsters that are made")
    |> mes("of a living gelatinous substance.")
    |> mes("They're cute, and move by")
    |> mes("bouncing.")
    |> mes("^0099FFItem Drops^000000: Jellopy, Sticky Mucus,")
    |> mes("Apple, Empty Bottle, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("2. Roda Frog")
    |> mes("Amphibious frogs that have an")
    |> mes("annoying croak. In some countries,")
    |> mes("their legs are a delicacy.")
    |> mes("^0099FFItem Drops^000000: Sticky Webfoot, Spawn,")
    |> mes("Green Herb, Empty Bottle")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("3. Spore")
    |> mes("Mushroom-like monsters that utilise")
    |> mes("mycelial reproduction. Usually live")
    |> mes("in forests or dungeons.")
    |> mes("^0099FFItem Drops^000000: Spore, Red Herb, Blue")
    |> mes("Herb")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("4. Goblin")
    |> mes("Small, mask wearing monsters that")
    |> mes("viciously attack passerby's. There")
    |> mes("seem to be different types that use")
    |> mes("different weapons.")
    |> mes("^0099FFItem Drops^000000: Yellow Herb, Red")
    |> mes("Herb")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("5. Thara Frog")
    |> mes("Red Frogs that are much stronger")
    |> mes("than the green Roda Frogs. They")
    |> mes("also produce an annoying croaking")
    |> mes("noise.")
    |> mes("^0099FFItem Drops^000000: Spawn, Scell, Sticky")
    |> mes("Webfoot")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("6. Phen")
    |> mes("A blue fish with a pointed nose and")
    |> mes("sad, incredibly sad, vacant eyes.")
    |> mes("^0099FFItem Drops^000000: Fish Tail, Sharp Scale,")
    |> mes("Meat, Fin")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("7. Marse")
    |> mes("A miniature squid with miniature")
    |> mes("tentacles. How it moves through")
    |> mes("water with those tiny things is")
    |> mes("still a scientific mystery.")
    |> mes("^0099FFItem Drops^000000: Squid Ink, Tentacle")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("8. Obeaune")
    |> mes("A female Mermaid that attacks with")
    |> mes("its wild, flowing hair. Whether or")
    |> mes("not its male version is Merman is")
    |> mes("still under debate.")
    |> mes("^0099FFItem Drops^000000: Heart of Mermaid, Fin")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("9. Sohee")
    |> mes("A female Ghost that harbours a deep")
    |> mes("grudge. Although she is usually")
    |> mes("crying, she can become fierce upon")
    |> mes("encountering the living.")
    |> mes("^0099FFItem Drops^000000: Black Hair, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("10. Marc")
    |> mes("A proud looking Sea Horse that sort")
    |> mes("of looks like a dragon.")
    |> mes("Unfortunately, you can't ride it.")
    |> mes("^0099FFItem Drops^000000: Gill, Fin")
    |> next()
    |> mes("^FF0000[Vol. 2: Medium Water Monsters]^000000")
    |> mes("11. Deviace")
    |> mes("Fish monster with a big mouth")
    |> mes("attached to a suction cup. Small,")
    |> mes("strong, and sort of looks like a")
    |> mes("watermelon.")
    |> mes("^0099FFItem Drops^000000: Ancient Tooth, Ancient")
    |> mes("Lips")
    |> next()
  end

  defp great_water(ctx) do
    ctx
    |> mes("^FF0000[Vol. 3: Great Water Monsters]^000000")
    |> mes("1. Ambernite")
    |> mes("A snail shaped monster, it is")
    |> mes("highly strong offense and defense.")
    |> mes("However, it is incredibly slow like")
    |> mes("all other snails.")
    |> mes("^0099FFItem Drops^000000: Snail's Shell,")
    |> mes("Garlet, Shell, Solid Shell")
    |> next()
    |> mes("^FF0000[Vol. 3: Great Water Monsters]^000000")
    |> mes("2. Sword Fish")
    |> mes("Fish Monster with a sharp, long nose")
    |> mes("that's just like a sword. Although it")
    |> mes("has googly eyes, it's a dangerous")
    |> mes("monster. Why wasn't it named Sword")
    |> mes("Nose Fish?")
    |> mes("^0099FFItem Drops^000000: Sharp Scale, Gill")
    |> next()
  end

  defp wind(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_wind() |> wind()
      2 -> ctx |> medium_wind() |> wind()
      3 -> ctx |> great_wind() |> wind()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_wind(ctx) do
    ctx
    |> mes("^FF0000[Vol. 4: Small Wind Monsters]^000000")
    |> mes("1. Chonchon")
    |> mes("Fly monsters that move with great")
    |> mes("speed. Amazingly, they can heal in")
    |> mes("the presense of fecal matter.")
    |> mes("^0099FFItem Drops^000000: Shell, Jellopy, Fly")
    |> mes("Wing")
    |> next()
    |> mes("^FF0000[Vol. 4: Small Wind Monsters]^000000")
    |> mes("2. Hornet")
    |> mes("Usually benign, they will attack in")
    |> mes("groups if one of them is harmed.")
    |> mes("^0099FFItem Drops^000000: Bee Sting, Jellopy,")
    |> mes("Green Herb")
    |> next()
    |> mes("^FF0000[Vol. 4: Small Wind Monsters]^000000")
    |> mes("3. Creamy")
    |> mes("A flying monster with beautiful")
    |> mes("wings. It will escape by")
    |> mes("teleporting if it thinks that it is")
    |> mes("in grave danger.")
    |> mes("^0099FFItem Drops^000000: Powder of Butterfly,")
    |> mes("Honey, Butterfly Wing, Flower")
    |> next()
    |> mes("^FF0000[Vol. 4: Small Wind Monsters]^000000")
    |> mes("4. Stainer")
    |> mes("Tiny little insect with a splended,")
    |> mes("ladybug-like shell. It can sense")
    |> mes("magic and will attack once a spell")
    |> mes("begins casting.")
    |> mes("^0099FFItem Drops^000000: Rainbow Shell, Garlet")
    |> mes("Shell, Solid Shell")
    |> next()
    |> mes("^FF0000[Vol. 4: Small Wind Monsters]^000000")
    |> mes("5. Steel Chonchon")
    |> mes("Similar to Chonchon, but is yellow")
    |> mes("and green. It picks up everything")
    |> mes("from the ground, so be careful not")
    |> mes("to drop items.")
    |> mes("^0099FFItem Drops^000000: Garlet, Shell, Solid")
    |> mes("Shell")
    |> next()
    |> mes("^FF0000[Vol. 4: Small Wind Monsters]^000000")
    |> mes("6. Dustiness")
    |> mes("This flying monsters has a high")
    |> mes("dodge rate, so if you have low")
    |> mes("attack accuracy, you may want to")
    |> mes("leave it alone.")
    |> mes("^0099FFItem Drops^000000: Moth Dust, Moth Wing")
    |> mes("Insect Feeler, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 4: Small Wind Monsters]^000000")
    |> mes("7. Hunter Fly")
    |> mes("Winged insect covered in the blood")
    |> mes("of innocents. It's incredibly")
    |> mes("quick, as well as strong. Novices")
    |> mes("must flee from this monster at all")
    |> mes("cost.")
    |> mes("^0099FFItem Drops^000000: Solid Shell, Zargon")
    |> next()
  end

  defp medium_wind(ctx) do
    ctx
    |> mes("^FF0000[Vol. 5: Medium Wind Monsters]^000000")
    |> mes("1. Condor")
    |> mes("A bald, funny looking vulture-like")
    |> mes("bird. They tend to attack in a")
    |> mes("group if one of them is")
    |> mes("threatened.")
    |> mes("^0099FFItem Drops^000000: Talon, Arrow, Meat,")
    |> mes("Feather of Birds")
    |> next()
    |> mes("^FF0000[Vol. 5: Medium Wind Monsters]^000000")
    |> mes("2. Cobold the 1st")
    |> mes("A monster looks like a baby wolf,")
    |> mes("but it is smart enough to make and")
    |> mes("use tools. Although Kobolds are")
    |> mes("cute, they're actually quite")
    |> mes("hostile.")
    |> mes("^0099FFItem Drops^000000: Blue Hair, Zargon,")
    |> mes("Yellow Herb")
    |> next()
    |> mes("^FF0000[Vol. 5: Medium Wind Monsters]^000000")
    |> mes("3. Petite")
    |> mes("A tiny, cute flying Dragon. There")
    |> mes("is another kind of Petite that")
    |> mes("walks, but it is of the Earth")
    |> mes("property.")
    |> mes("^0099FFItem Drops^000000: Dragon Canine, Dragon")
    |> mes("Tail, Zargon")
    |> next()
  end

  defp great_wind(ctx) do
    ctx
    |> mes("^FF0000[Vol. 6: Great Wind Monsters]^000000")
    |> mes("1. Joker")
    |> mes("A large, enchanted playing card. If")
    |> mes("you don't have good attack")
    |> mes("accuracy, the stakes are against")
    |> mes("you when fighting Joker.")
    |> mes("^0099FFItem Drops^000000: High Heels")
    |> next()
  end

  defp ghost(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_ghost() |> ghost()
      2 -> ctx |> medium_ghost() |> ghost()
      3 -> ctx |> great_ghost() |> ghost()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_ghost(ctx) do
    ctx
    |> mes("^FF0000[Vol. 7: Small Ghost Monsters]^000000")
    |> mes("1. Whisper")
    |> mes("A piece of living fabric that gives")
    |> mes("off spooky vibes. Sometimes, it")
    |> mes("likes to turn invisible...")
    |> mes("^0099FFItem Drops^000000: Fabric")
    |> next()
    |> mes("^FF0000[Vol. 7: Small Ghost Monsters]^000000")
    |> mes("2. Marionette")
    |> mes("A monster reborn as a cursed doll")
    |> mes("that is bound to strings attached")
    |> mes("to wooden sticks.")
    |> mes("^0099FFItem Drops^000000: Golden Hair, Trunk")
    |> next()
  end

  defp medium_ghost(ctx) do
    ctx
    |> mes("^FF0000[Vol. 8: Medium Ghost Monsters]^000000")
    |> mes("1. Eggyra")
    |> mes("A weird, robotic egg looking thing")
    |> mes("that waddles when it walks. No one")
    |> mes("knows where these things come")
    |> mes("from.")
    |> mes("^0099FFItem Drops^000000: Scell, Sticky Mucus,")
    |> mes("Red Herb")
    |> next()
  end

  defp great_ghost(ctx) do
    ctx
    |> mes("^FF0000[Vol. 9: Great Ghost Monsters]^000000")
    |> mes("1. Nightmare")
    |> mes("A ghostly horse that radiates a")
    |> mes("violet aura of evil.")
    |> mes("^0099FFItem Drops^000000: Horseshoe, Blue Herb")
    |> next()
    |> mes("^FF0000[Vol. 9: Great Ghost Monsters]^000000")
    |> mes("2. Medusa")
    |> mes("Monster with hair composed of")
    |> mes("snakes. It is rumoured to turn")
    |> mes("people into stone if they look into")
    |> mes("her eyes.")
    |> mes("^0099FFItem Drops^000000: Medusa Head, Horrendous")
    |> mes("Hair, White Herb")
    |> next()
  end
end
