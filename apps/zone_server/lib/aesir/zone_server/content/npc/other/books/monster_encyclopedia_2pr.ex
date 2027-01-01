defmodule Aesir.ZoneServer.Content.Npc.Other.Books.MonsterEncyclopedia2pr do
  @moduledoc """
  Monster Encyclopedia covering Earth, Fire and Neutral monsters.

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
        x: 159,
        y: 56,
        dir: 4,
        sprite: 111,
        name: "Monster Encyclopedia",
        scope: :shared,
        unique_name: "Monster Encyclopedia#2pr"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, property} =
      ctx
      |> mes("^FF0000[Monster Encyclopedia]^000000")
      |> mes("This is a Monster Encyclopedia")
      |> mes("containing information on Earth,")
      |> mes("Fire and Neutral property")
      |> mes("monsters.")
      |> next()
      |> select([
        "Earth Property Monsters",
        "Fire Property Monsters",
        "Neutral Property Monsters",
        "Cancel"
      ])

    case property do
      1 -> earth(ctx)
      2 -> fire(ctx)
      3 -> neutral(ctx)
      4 -> close(ctx)
      _ -> ctx
    end
  end

  @sizes ["Small Sized Monsters", "Medium Sized Monsters", "Great Sized Monsters", "Cancel"]

  defp earth(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_earth() |> earth()
      2 -> ctx |> medium_earth() |> earth()
      3 -> ctx |> great_earth() |> earth()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_earth(ctx) do
    ctx
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("1. Fabre")
    |> mes("The weak and small larva of Creamy.")
    |> mes("Although some say it is cute, the")
    |> mes("author must disagree.")
    |> mes("Whole-heartedly.")
    |> mes("^0099FFItem Drops^000000: Feather, Fluff, Green")
    |> mes("Herb, Clover")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("2. Pupa")
    |> mes("Monster that is the pupal stage of")
    |> mes("Fabre. It doesn't attack at all, so")
    |> mes("it's easy to kill for Novices.")
    |> mes("^0099FFItem Drops^000000: Chrysalis, Sticky")
    |> mes("Mucus")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("3. Martin")
    |> mes("An adorable mole wearing a safety")
    |> mes("helmet. He's deathly afraid of")
    |> mes("cave-ins and occasionally stops to")
    |> mes("cower in fear.")
    |> mes("^0099FFItem Drops^000000: Mole Whiskers, Mole")
    |> mes("Claw")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("4. Savage Bebe")
    |> mes("Tiny, pink baby Savage. It's")
    |> mes("disheartening to know that it grows")
    |> mes("up to become ugly-looking.")
    |> mes("^0099FFItem Drops^000000: Animal Skin, Meat,")
    |> mes("Arrow, Feather")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("5. Andre")
    |> mes("A kind of worker ant, Andres are")
    |> mes("yellow, very diligent and gather")
    |> mes("everything in sight for the Queen")
    |> mes("Ant.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("6. Coco")
    |> mes("A small Squirrel with dark")
    |> mes("piercing eyes. It's always holding")
    |> mes("an Acorn, and would be cute if it")
    |> mes("didn't always have a look of utter")
    |> mes("contempt.")
    |> mes("^0099FFItem Drops^000000: Acorn, Fluff, Animal")
    |> mes("Skin, Sweet Potato")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("7. Piere")
    |> mes("Pieres are green worker ants that")
    |> mes("are subtly different than Andres.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("8. Smokie")
    |> mes("A chubby little raccoon that loves")
    |> mes("nothing better than to scamper.")
    |> mes("It's rumored to use a magic leaf to")
    |> mes("become invisible!")
    |> mes("^0099FFItem Drops^000000: Raccoon Leaf, Animal")
    |> mes("Skin, Sweet Potato")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("9. Deniro")
    |> mes("Red worker ants that live to serve")
    |> mes("the Queen Ant. If there's anything")
    |> mes("on the ground, they'll pick it up.")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Garlet,")
    |> mes("Sticky Mucus, Shell")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("10. Yoyo")
    |> mes("A naughty monkey that picks up")
    |> mes("anything from the ground. They're")
    |> mes("very quick and will gang up on you")
    |> mes("if you attack just one of them.")
    |> mes("^0099FFItem Drops^000000: Yoyo Tail, Banana,")
    |> mes("Yellow Herb, Animal Skin")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("11. Vitata")
    |> mes("Plump worker ants that heal the")
    |> mes("other ants in their colony. When")
    |> mes("killed their bodies leak... honey?")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Scell,")
    |> mes("Honey")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("12. Caramel")
    |> mes("An adorable porcupine with tiny")
    |> mes("spiky quills. However, it gets")
    |> mes("incredibly angry when touched.")
    |> mes("^0099FFItem Drops^000000: Porcupine Quill,")
    |> mes("Animal Skin")
    |> next()
    |> mes("^FF0000[Vol. 10: Small Earth Monsters]^000000")
    |> mes("13. Giearth")
    |> mes("An elderly pixie that wanders caves")
    |> mes("to gather ores. They're incredible")
    |> mes("chain smokers.")
    |> mes("^0099FFItem Drops^000000: Old Pixie's Moustache")
    |> next()
  end

  defp medium_earth(ctx) do
    ctx
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("1. Willow")
    |> mes("Creature reborn from an old tree.")
    |> mes("Its features and the sounds it")
    |> mes("makes are incredibly eerie.")
    |> mes("^0099FFItem Drops^000000: Tree Root, Trunk, Red")
    |> mes("Herb, Sweet Potato")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("2. Rocker")
    |> mes("A lazy grasshopper that loves to")
    |> mes("play the violin, just like in")
    |> mes("Aesop's fable.")
    |> mes("^0099FFItem Drops^000000: Grasshopper's Leg,")
    |> mes("Jellopy")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("3. Mandragora")
    |> mes("Although it stays in the same")
    |> mes("place, it can attack passerby from")
    |> mes("a distance using underground")
    |> mes("stalks.")
    |> mes("^0099FFItem Drops^000000: Stem, Green Herb,")
    |> mes("Shoot")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("4. Wolf")
    |> mes("Wild, roving wolves with blue")
    |> mes("manes. They tend to attack as a")
    |> mes("pack when even one of them is")
    |> mes("threatened.")
    |> mes("^0099FFItem Drops^000000: Wolf Claw, Meat,")
    |> mes("Monster's Feed, Animal Skin")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("5. Snake")
    |> mes("Green snake that lives in the")
    |> mes("forests and deserts. They're not")
    |> mes("poisonous, but their bites still")
    |> mes("hurt.")
    |> mes("^0099FFItem Drops^000000: Snake Scale, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("6. Horn")
    |> mes("Although it looks fierce, it's")
    |> mes("actually a peaceful insect. It")
    |> mes("roams around fields with a")
    |> mes("crunching sound.")
    |> mes("^0099FFItem Drops^000000: Horn, Shell, Solid")
    |> mes("Shell")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("7. Orc Warrior")
    |> mes("A warrior of the proud race of")
    |> mes("Orcs. At one time, Orcs and humans")
    |> mes("were allies, but now they are")
    |> mes("bitter enemies.")
    |> mes("^0099FFItem Drops^000000: Orcish Voucher")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("8. Hode")
    |> mes("A huge earthworm that usually hides")
    |> mes("under the ground. It can usually be")
    |> mes("found in the desert.")
    |> mes("^0099FFItem Drops^000000: Earthworm Peeling,")
    |> mes("Sticky Mucus")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("9. Mantis")
    |> mes("It wanders about fields, waving a")
    |> mes("tiny fan. An entire martial arts")
    |> mes("style is based on the movements of")
    |> mes("this insect.")
    |> mes("^0099FFItem Drops^000000: Mantis Scythe, Scell")
    |> mes("Solid Shell, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("10. Savage")
    |> mes("A wild boar that walks around,")
    |> mes("grunting restlessly. Its rough")
    |> mes("looking tusks make it hard to")
    |> mes("believe it was cute as a baby.")
    |> mes("^0099FFItem Drops^000000: Mane, Animal Skin")
    |> next()
    |> mes("^FF0000[Vol. 11: Medium Earth Monsters]^000000")
    |> mes("11. Petite")
    |> mes("Cute, walking Dragon. There is")
    |> mes("another kind of Petite that flys,")
    |> mes("but it is of the Wind property.")
    |> mes("^0099FFItem Drops^000000: Dragon Canine, Dragon")
    |> mes("Tail, Zargon")
    |> next()
  end

  defp great_earth(ctx) do
    ctx
    |> mes("^FF0000[Vol. 12: Great Earth Monsters]^000000")
    |> mes("1. Worm Tail")
    |> mes("A strange monster that uses")
    |> mes("whiping attacks with a tail that")
    |> mes("looks like a blade of grass.")
    |> mes("^0099FFItem Drops^000000: Pointed Scale, Yellow")
    |> mes("Herb")
    |> next()
    |> mes("^FF0000[Vol. 12: Great Earth Monsters]^000000")
    |> mes("2. Muka")
    |> mes("Cute Cactus commonly found in the")
    |> mes("desert. It tries to threaten")
    |> mes("passerby with its growls, but its")
    |> mes("noises are too funny to be scary.")
    |> mes("^0099FFItem Drops^000000: Cactus Needle, Empty")
    |> mes("Bottle, Green Herb, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 12: Great Earth Monsters]^000000")
    |> mes("3. Bigfoot")
    |> mes("Although its name may be")
    |> mes("misleading, Bigfoot is actually a")
    |> mes("large bera. It walks like it owns")
    |> mes("the forest, and it does.")
    |> mes("^0099FFItem Drops^000000: Bear's Foot Skin,")
    |> mes("Animal Skin, Sweet Potato")
    |> next()
    |> mes("^FF0000[Vol. 12: Great Earth Monsters]^000000")
    |> mes("4. Flora")
    |> mes("A man-eating plant. Its parts are")
    |> mes("considered useful for Alchemists to")
    |> mes("make monsters of their own...")
    |> mes("^0099FFItem Drops^000000: Maneater Blossom, Stem")
    |> next()
  end

  defp fire(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_fire() |> fire()
      2 -> ctx |> medium_fire() |> fire()
      3 -> ctx |> great_fire() |> fire()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_fire(ctx) do
    ctx
    |> mes("^FF0000[Vol. 13: Small Fire Monsters]^000000")
    |> mes("1. Picky")
    |> mes("Cute little chick that may grow up")
    |> mes("to be a Peco Peco, unless, of")
    |> mes("course, you kill it.")
    |> mes("^0099FFItem Drops^000000: Feather of Birds,")
    |> mes("Feather, Red Herb, Milk")
    |> next()
    |> mes("^FF0000[Vol. 13: Small Fire Monsters]^000000")
    |> mes("2. Baby Desert Wolf")
    |> mes("A Baby Desert Wolf that tires to")
    |> mes("threaten adventurers with its cute,")
    |> mes("little yelps.")
    |> mes("^0099FFItem Drops^000000: Animal Skin, Meat")
    |> next()
    |> mes("^FF0000[Vol. 13: Small Fire Monsters]^000000")
    |> mes("3. Horong,")
    |> mes("An eerie-looking, violent fireball.")
    |> mes("It's useless to use hiding skills")
    |> mes("near this vengeful spirit.")
    |> mes("^0099FFItem Drops^000000: Stone Heart, Zargon,")
    |> mes("Fire Arrow")
    |> next()
  end

  defp medium_fire(ctx) do
    ctx
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("1. Drops")
    |> mes("The desert version of the Poring")
    |> mes("that has a pale orange colour. It")
    |> mes("seems a tiny bit stronger than")
    |> mes("Poring, though.")
    |> mes("^0099FFItem Drops^000000: Jellopy, Sticky Mucus,")
    |> mes("Apple, Empty Bottle, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("2. Elder Willow")
    |> mes("The elderly version of the Willow")
    |> mes("monster. It's red and can even use")
    |> mes("some magic.")
    |> mes("^0099FFItem Drops^000000: Resin, Trunk, Sweet")
    |> mes("Potato")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("3. Metaller")
    |> mes("The evolved form of Rocker. It is")
    |> mes("dim brown and lives in the desert.")
    |> mes("This cricket will pick items up")
    |> mes("from the ground.")
    |> mes("^0099FFItem Drops^000000: Red Blood,")
    |> mes("Grasshopper's Leg, Scell, Shell")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("4. Zerom")
    |> mes("An undead slave. Sadly, not even")
    |> mes("death will bring peace to the")
    |> mes("abusive hours of labor Zerom")
    |> mes("suffers from his Pharaoh.")
    |> mes("^0099FFItem Drops^000000: Panties")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("5. Scorpion")
    |> mes("Scorpions can be found in areas")
    |> mes("where there is desert. It has a")
    |> mes("beautiful colour, but can be")
    |> mes("dangerous.")
    |> mes("^0099FFItem Drops^000000: Scorpion Tail, Green")
    |> mes("Herb, Yellow Herb")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("6. Desert Wolf")
    |> mes("Wolves in the desert are much")
    |> mes("stronger than those living in the")
    |> mes("forset. If you strike one, you'll")
    |> mes("have to deal with the whole pack.")
    |> mes("Item Drops; Animal Skin, Mink")
    |> mes("Coat, Meat, Wolf Claw")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("7. Frilldora")
    |> mes("Lizard with a frilly, fan-like")
    |> mes("neck. Although it looks rediculous,")
    |> mes("it's actually pretty strong.")
    |> mes("^0099FFItem Drops^000000: Frill, Reptile Tongue,")
    |> mes("Red Herb, Zargon")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("8. Cobold the 3rd")
    |> mes("A blue, wolf-like monster that is")
    |> mes("amazingly cuddly. However, all")
    |> mes("Kobolds have sworn to hate humans.")
    |> mes("There are different kinds of")
    |> mes("Kobolds that use different")
    |> mes("weapons.")
    |> mes("^0099FFItem Drops^000000: Blue Hair, Zargon,")
    |> mes("Yellow Herb")
    |> next()
    |> mes("^FF0000[Vol. 14: Medium Fire Monsters]^000000")
    |> mes("9. Jakk")
    |> mes("A spooky, Pumpkin-headed monster")
    |> mes("that dresses in a slick formal")
    |> mes("suit. It's been known to invade")
    |> mes("Prontera on St. Hallow's Eve in the")
    |> mes("past.")
    |> mes("^0099FFItem Drops^000000: Jack'o'Pumpkin, Zargon")
    |> next()
  end

  defp great_fire(ctx) do
    ctx
    |> mes("^FF0000[Vol. 15: Great Fire Monsters]^000000")
    |> mes("1. Peco Peco")
    |> mes("Nowadays peco peco is popular as a")
    |> mes("vehicle for Knights and Crusaders.")
    |> mes("They live in the Desert or Forest")
    |> mes("and will also attack in packs if")
    |> mes("one of them is threatened.")
    |> mes("^0099FFItem Drops^000000: Bill of Birds, Yellow")
    |> mes("Herb, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 15: Great Fire Monsters]^000000")
    |> mes("2. Marduk")
    |> mes("A gangly wizard of darkness. Look")
    |> mes("out, it knows magic!")
    |> mes("^0099FFItem Drops^000000: Flame Heart")
    |> next()
  end

  defp neutral(ctx) do
    {ctx, size} = select(ctx, @sizes)

    case size do
      1 -> ctx |> small_neutral() |> neutral()
      2 -> ctx |> medium_neutral() |> neutral()
      3 -> ctx |> great_neutral() |> neutral()
      4 -> close(ctx)
      _ -> ctx
    end
  end

  defp small_neutral(ctx) do
    ctx
    |> mes("^FF0000[Vol. 16: Small Neutral Monsters]^000000")
    |> mes("1. Lunatic")
    |> mes("A shaggy monster that looks kind of")
    |> mes("like a rabbit. Although some may")
    |> mes("think it's cute, the author")
    |> mes("believes it to be absolutely")
    |> mes("hideous. Perhaps that is because of")
    |> mes("his alleriges.")
    |> mes("^0099FFItem Drops^000000: Clover, Feather,")
    |> mes("Carrot, Red Herb")
    |> next()
    |> mes("^FF0000[Vol. 16: Small Neutral Monsters]^000000")
    |> mes("2. Peco Peco Egg")
    |> mes("The egg of a Peco Peco. It's small,")
    |> mes("and defenseless, making it a")
    |> mes("perfect target for Novices.")
    |> mes("^0099FFItem Drops^000000: Shell, Red Herb,")
    |> mes("Empty Bottle")
    |> next()
    |> mes("^FF0000[Vol. 16: Small Neutral Monsters]^000000")
    |> mes("3. Ant Egg")
    |> mes("An Ant Egg that is also")
    |> mes("defenseless. Some of them actually")
    |> mes("hatch, though.")
    |> mes("^0099FFItem Drops^000000: Shell, Jellopy, Sticky")
    |> mes("Mucus, Empty Bottle")
    |> next()
    |> mes("^FF0000[Vol. 16: Small Neutral Monsters]^000000")
    |> mes("4. Baby Thief Bug")
    |> mes("Dirty, filthy Creatures that tend")
    |> mes("to work in groups. Whatever you do,")
    |> mes("don't let them pollute the Prontera")
    |> mes("Culvert, it'd be a disaster!")
    |> mes("^0099FFItem Drops^000000: Worm Peeling, Red Herb,")
    |> mes("Jellopy")
    |> next()
  end

  defp medium_neutral(ctx) do
    ctx
    |> mes("^FF0000[Vol. 17: Medium Neutral Monsters]^000000")
    |> mes("^0099FF...^000000")
    |> next()
    |> mes("^FF0000[Vol. 17: Medium Neutral Monsters]^000000")
    |> mes("^0099FF...^000000")
    |> mes("^0099FF......^000000")
    |> next()
    |> mes("^0099FFSome pages seem to have been ripped^000000")
    |> mes("^0099FFout of this book, and replaced with^000000")
    |> mes("^0099FFpinups of the Isis monster. It^000000")
    |> mes("^0099FFlooks like you'll need to learn^000000")
    |> mes("^0099FFabout Neutral, medium sizd^000000")
    |> mes("^0099FFmonsters on your own.^000000")
    |> next()
  end

  defp great_neutral(ctx) do
    ctx
    |> mes("^FF0000[Vol. 18: Great Neutral Monsters]^000000")
    |> mes("1. Golem")
    |> mes("A being of living stone that has")
    |> mes("been enchanted with black magic. It")
    |> mes("can recognise spell casting, but")
    |> mes("moves incredibly slowly due to its")
    |> mes("weight problem.")
    |> mes("^0099FFItem Drops^000000: Scell")
    |> next()
  end
end
