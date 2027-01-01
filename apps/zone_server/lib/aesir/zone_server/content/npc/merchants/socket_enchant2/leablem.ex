defmodule Aesir.ZoneServer.Content.Npc.Merchants.SocketEnchant2.Leablem do
  @moduledoc """
  Slot technician, younger brother of Seiyablem, with his own list of weapons and armor.

  ## Behavior

  - Turns away anyone without room for one more item.
  - Sorts equipment into C, B, A and S Class. The class decides the fee, the materials and the odds
    of the attempt, which `FuncSocket2` carries out.
  - Lets slip a forbidden service for the Hat of the Sun God: 2 Gold and 200,000,000 zeny for a 90%
    chance. The hat, the Gold and the zeny are consumed on success and on failure.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Gepard
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/socket_enchant2.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{name: "Leablem", scope: :shared, unique_name: "SocketEnchant2", hidden_name: "dummy"},
      %{
        map: "payon",
        x: 236,
        y: 199,
        dir: 3,
        sprite: 86,
        name: "Leablem",
        scope: :shared,
        unique_name: "Leablem#pay"
      },
      %{
        map: "lighthalzen",
        x: 96,
        y: 137,
        dir: 3,
        sprite: 86,
        name: "Leablem",
        scope: :shared,
        unique_name: "Leablem#lhz"
      },
      %{
        map: "prt_in",
        x: 22,
        y: 60,
        dir: 6,
        sprite: 86,
        name: "Leablem",
        scope: :shared,
        unique_name: "Leablem#prt"
      },
      %{
        map: "moc_ruins",
        x: 154,
        y: 86,
        dir: 3,
        sprite: 86,
        name: "Leablem",
        scope: :pre_renewal,
        unique_name: "Leablem#moc"
      },
      %{
        map: "morocc",
        x: 270,
        y: 159,
        dir: 3,
        sprite: 86,
        name: "Leablem",
        scope: :renewal,
        unique_name: "Leablem#moc"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FuncSocket2

  @gold 969
  @sun_god_hat 5022
  @slotted_sun_god_hat 5353
  @sun_god_hat_fee 200_000_000

  # Menu label, then the `FuncSocket2.call/2` arguments: item, slotted item, exclusive roll bounds,
  # fee in thousands of zeny, and one or two material and amount pairs.
  @weapons %{
    c_class: [
      {"Book of Mother Earth", [1554, 1569, 40, 66, 200, 1010, 10]},
      {"Book of Billows", [1553, 1568, 40, 66, 200, 1010, 10]},
      {"Book of Gust of Wind", [1556, 1571, 40, 66, 200, 1010, 10]},
      {"Book of the Blazing Sun", [1555, 1570, 40, 66, 200, 1010, 10]}
    ],
    b_class: [
      {"Orcish Axe", [1304, 1309, 40, 66, 200, 984, 1]},
      {"Scimiter", [1113, 1114, 40, 66, 200, 984, 1]},
      {"Spike", [1523, 1538, 40, 61, 300, 984, 1]}
    ],
    a_class: [
      {"Dragon Killer", [13001, 13030, 40, 61, 500, 984, 2]},
      {"Katar of Quaking", [1257, 1276, 40, 66, 500, 984, 2]},
      {"Katar of Raging Blaze", [1258, 1277, 40, 66, 500, 984, 2]},
      {"Katar of Frozen Icicle", [1256, 1275, 40, 66, 500, 984, 2]},
      {"Katar of Piercing Wind", [1259, 1278, 40, 66, 500, 984, 2]},
      {"Golden Mace", [1524, 1539, 40, 61, 500, 984, 2]},
      {"Oriental Lute", [1918, 1922, 40, 61, 500, 984, 2]},
      {"Queen's Whip", [1970, 1976, 40, 61, 500, 984, 2]},
      {"Spectral Spear", [1477, 1479, 40, 56, 500, 984, 2]},
      {"Gae Bolg", [1474, 1480, 40, 56, 500, 984, 2]},
      {"Schweizersabel", [1167, 1178, 40, 61, 500, 984, 2]}
    ],
    s_class: [
      {"Zephyrus", [1468, 1481, 40, 51, 1000, 984, 5, 999, 10]},
      {"Mailbreaker", [1225, 13032, 40, 51, 1000, 984, 5, 999, 10]},
      {"Dragon Slayer", [1166, 1180, 40, 51, 1000, 984, 5, 999, 10]},
      {"Swordbreaker", [1224, 13031, 40, 51, 1000, 984, 5, 999, 10]},
      {"Assasin Dagger", [1232, 13033, 40, 51, 1000, 984, 5, 999, 10]},
      {"Grand Cross", [1528, 1540, 40, 51, 1000, 984, 5, 999, 10]},
      {"Executioner", [1169, 1179, 40, 51, 1000, 984, 5, 999, 10]}
    ]
  }

  @armors %{
    c_class: [
      {"Sunflower", [2253, 5351, 40, 66, 100, 999, 3]},
      {"Ph.D Hat", [5012, 5347, 40, 66, 100, 999, 3]},
      {"Big Ribbon", [2244, 5348, 40, 66, 100, 999, 5]},
      {"Boys Cap", [5016, 5349, 40, 66, 100, 999, 5]}
    ],
    b_class: [
      {"Skull Ring", [2609, 2715, 40, 61, 300, 999, 5]},
      {"High Heels", [2409, 2432, 40, 61, 300, 999, 5]}
    ],
    a_class: [
      # The narrower bounds are intended: this one succeeds 10% of the time.
      {"Pirate Bandana", [2287, 5350, 50, 61, 500, 985, 1]},
      {"Black Leather Boots", [2425, 2434, 40, 51, 500, 985, 1]}
    ],
    s_class: [
      {"Mage Coat", [2334, 2372, 40, 51, 1000, 985, 1]},
      {"Holy Robe", [2327, 2373, 45, 51, 1000, 985, 1]},
      {"Sacred Mission", [2111, 2128, 45, 51, 1000, 985, 1]},
      {"Undershirt", [2522, 2523, 45, 51, 1000, 985, 1]},
      {"Pantie", [2339, 2371, 45, 51, 1000, 985, 1]}
    ]
  }

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0, do: overloaded(ctx), else: welcome(ctx)
  end

  defp overloaded(ctx) do
    ctx
    |> mes("- Wait a minute !! -")
    |> mes("- Currently you're carrying -")
    |> mes("- too many items with you. -")
    |> mes("- Please try again -")
    |> mes("- after you lose some weight. -")
    |> close()
  end

  defp welcome(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Leablem]")
      |> mes("Good day. My name is Leablem,")
      |> mes("and I'm a technician that specializes in")
      |> mes("adding slots to weapons and armors.")
      |> mes("It can be very hard sometimes, but I like")
      |> mes("what I do, and take pride in it.")
      |> next()
      |> mes("[Leablem]")
      |> mes("I've learned most of the things from my brother, Seyablem,")
      |> mes("but I think I still have a lot to learn.")
      |> mes("So please understand my slotting services are limited,")
      |> mes("unlike my brother Seyablem.")
      |> next()
      |> mes("[Leablem]")
      |> mes("My brother wasn't so happy to teach me")
      |> mes("his skills because he was worried that his skills")
      |> mes("wouldn't be unique anymore. He did, however, his best")
      |> mes("to teach me.")
      |> next()
      |> mes("[Leablem]")
      |> mes("Thanks to him, I've learned lots of things.")
      |> mes("I'm not very confident")
      |> mes("in trying many different things,")
      |> mes("but I'll do what")
      |> mes("I can do for now.")
      |> next()
      |> mes("[Leablem]")
      |> mes("In fact, there's one thing")
      |> mes("that my brother doesn't want me to do.")
      |> mes("I don't want to upset him, so...let's just skip that part.")
      |> mes("I'll say no more about it!")
      |> next()
      |> mes("[Leablem]")
      |> mes("Anyways, do you have any equipment")
      |> mes("which you'd like to add to the slots?")
      |> mes("My service charge, the materials,")
      |> mes("and the success chance all depend on")
      |> mes("the specific item I'm working on.")
      |> next()
      |> select(["Weapon", "Armor", "About that thing you skipped", "More information", "Quit"])

    case choice do
      1 -> equipment_classes(ctx, "weapon", @weapons)
      2 -> equipment_classes(ctx, "armor", @armors)
      3 -> forbidden_service(ctx)
      4 -> slot_information(ctx)
      5 -> ctx |> mes("[Leablem]") |> mes("Alright, then.") |> close()
      _ -> ctx
    end
  end

  defp equipment_classes(ctx, kind, equipment) do
    title = String.capitalize(kind)

    {ctx, choice} =
      ctx
      |> mes("[Leablem]")
      |> mes("#{title}, you said? Sure, no problem.")
      |> mes("#{title}s are divided into 4 different class")
      |> mes("depending on the work difficulty.")
      |> mes("C class is the easiest one, and S class is the hardest one.")
      |> mes("Which class would you like to try?")
      |> next()
      |> select(["C", "B", "A", "S"])

    case choice do
      1 ->
        ctx
        |> mes("[Leablem]")
        |> mes("C class, I see.")
        |> mes("So, what kind of #{kind} do you have?")
        |> offer(equipment.c_class)

      2 ->
        ctx
        |> mes("[Leablem]")
        |> mes("You have chosen average B class.")
        |> mes("So, what kind of #{kind} do you have?")
        |> offer(equipment.b_class)

      3 ->
        ctx
        |> mes("[Leablem]")
        |> mes("A class? You seem to want little too much. But, no problem.")
        |> mes("So, what kind of #{kind} do you have?")
        |> offer(equipment.a_class)

      4 ->
        ctx
        |> mes("[Leablem]")
        |> mes("Huh, S Class?! Oh my god, are you serious?*Tremble*")
        |> mes("So...which S class #{kind} would you like to make a slot?!")
        |> offer(equipment.s_class)

      _ ->
        ctx
    end
  end

  defp offer(ctx, equipment) do
    {labels, offers} = Enum.unzip(equipment)
    {ctx, choice} = ctx |> next() |> select(labels)

    case Enum.at(offers, choice - 1) do
      nil -> ctx
      args -> FuncSocket2.call(ctx, args)
    end
  end

  defp forbidden_service(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Leablem]")
      |> mes("Oh, it's nothing special, but he thinks")
      |> mes("it's not something for humans to mess with. ")
      |> mes("I don't want to upset my brother,")
      |> mes("so I'd better forget about it.")
      |> next()
      |> mes("[Leablem]")
      |> mes("...That service itself has a very high success chance,")
      |> mes("but requires a lot of materials and a high-rate service charge.")
      |> mes("I highly doubt that anyone would actually want to use")
      |> mes("the service, even if I did open it.")
      |> next()
      |> mes("[Leablem]")
      |> mes("...Ummm...")
      |> next()
      |> mes("[Leablem]")
      |> mes(".............")
      |> next()
      |> mes("[Leablem]")
      |> mes(".............")
      |> next()
      |> mes("[Leablem]")
      |> mes("You seem interested in using that service.")
      |> mes("If you want, I can at least tell you about it.")
      |> mes("But you must promise to keep this a secret.")
      |> mes("If my brother finds out what I'm about to tell you,")
      |> mes("he's gonna give me a beating!")
      |> next()
      |> mes("[Leablem]")
      |> mes("This special service has a 90% success chance,")
      |> mes("but requires 2 Gold and 2 hundred million zeny:")
      |> mes("I can add slots to the Hat of the Sun God.")
      |> next()
      |> mes("[Leablem]")
      |> mes("My brother said that, even since ancient times, it's forbidden to modify that hat.")
      |> mes("But I believe humans are too curious not to")
      |> mes("experiment, especially when it's forbidden.")
      |> mes("I just don't want my brother to yell at me. That's all.")
      |> next()
      |> select(["Use the Service", "Quit"])

    case choice do
      1 ->
        ctx = plead(ctx)

        if zeny(ctx) >= @sun_god_hat_fee and count_item(ctx, @gold) >= 2 and
             count_item(ctx, @sun_god_hat) > 0,
           do: slot_sun_god_hat(ctx),
           else: unprepared(ctx)

      2 ->
        ctx
        |> mes("[Leablem]")
        |> mes("Don't ever tell anyone")
        |> mes("about what I told you. Okay?")
        |> close()

      _ ->
        ctx
    end
  end

  defp plead(ctx) do
    ctx
    |> mes("[Leablem]")
    |> mes(".................")
    |> next()
    |> mes("[Leablem]")
    |> mes(".................")
    |> next()
    |> mes("[Leablem]")
    |> mes("...Wh... What? No!")
    |> mes("Giving me that dirty look")
    |> mes("won't make me do it!")
    |> mes("No, I said no! No is no! No!")
    |> next()
    |> mes("[Leablem]")
    |> mes("No, I won't! No!")
    |> next()
    |> mes("[Leablem]")
    |> mes("I can't do it...")
    |> next()
    |> mes("[Leablem]")
    |> mes("I can't do... It...")
    |> next()
    |> mes("[Leablem]")
    |> mes(".................")
    |> next()
    |> mes("[Leablem]")
    |> mes("Umm...")
    |> next()
    |> mes("[Leablem]")
    |> mes("You're so persistent. Okay, I'll make you an exception.")
    |> mes("Just don't tell anyone,")
    |> mes("especially my brother. Do you promise?")
    |> next()
    |> mes("[Leablem]")
    |> mes("Okay then, please bring me")
    |> mes("^FF00002 Gold, 2 hundred million zeny -- the service charge --,")
    |> mes("^FF0000and a Hat of the Sun God.")
    |> mes("^FF0000You know your chance of success is 90% with this, don't you?^000000")
    |> mes("We don't have time to waste,")
    |> mes("so let's get down to business right away.")
    |> next()
  end

  defp slot_sun_god_hat(ctx) do
    ctx =
      ctx
      |> mes("[Leablem]")
      |> mes("Shall we start now?")
      |> mes("Pray to your gods for good luck.")
      |> next()

    if Enum.random(1..100) in 5..94, do: sun_god_hat_slotted(ctx), else: sun_god_hat_lost(ctx)
  end

  defp sun_god_hat_slotted(ctx) do
    ctx
    |> specialeffect(:lord)
    |> mes("[Leablem]")
    |> mes("Excellent! Wow, I guess the 90% success chance is true!")
    |> mes("Look, the slot was added in the perfect place.")
    |> mes("Congratulations.")
    |> consume_sun_god_hat()
    |> give_item(@slotted_sun_god_hat, 1)
    |> next()
    |> mes("[Leablem]")
    |> mes("This is the first and last time I will do this for you.")
    |> mes("Don't ever tell anyone")
    |> mes("about this. Okay?")
    |> close()
  end

  defp sun_god_hat_lost(ctx) do
    ctx
    |> specialeffect(:sui_explosion)
    |> mes("[Leablem]")
    |> mes("Wah! Oh my god, we failed!")
    |> mes("My god, I guess we had the worst kind of luck...")
    |> mes("What should we do? ...This is why")
    |> mes("I didn't want to do in the first place!")
    |> consume_sun_god_hat()
    |> next()
    |> mes("[Leablem]")
    |> mes("No, don't ever ask me to do such a risky thing again!")
    |> mes("Bah~")
    |> close()
  end

  defp consume_sun_god_hat(ctx) do
    ctx
    |> delitem(@sun_god_hat, 1)
    |> delitem(@gold, 2)
    |> pay_zeny(@sun_god_hat_fee)
  end

  defp unprepared(ctx) do
    ctx
    |> mes("[Leablem]")
    |> mes("Umm...")
    |> next()
    |> mes("[Leablem]")
    |> mes("You don't have enough materials.")
    |> mes("Man, why did you even ask me to try?")
    |> mes("I'm not going to do this again for you,")
    |> mes("even if you bring enough materials. Bah~")
    |> close()
  end

  defp slot_information(ctx) do
    ctx
    |> mes("[Leablem]")
    |> mes("Do you want to know more information?")
    |> mes("Well, I don't think there's something")
    |> mes("that you specifically need to know.")
    |> mes("But I can at least give you a tip.")
    |> next()
    |> mes("[Leablem]")
    |> mes("The slot technicians in each town")
    |> mes("provide different slotting success chances")
    |> mes("depending on your equipment's upgrade level.")
    |> mes("I don't know if that's true,")
    |> mes("but I can see the difference in each town.")
    |> next()
    |> mes("[Leablem]")
    |> mes("For instance, a slot technician in one town")
    |> mes("provides a higher success chance to")
    |> mes("equipment items at higher upgrade levels,")
    |> mes("while a technician in another town has higher")
    |> mes("success at lower upgrade levels.")
    |> next()
    |> mes("[Leablem]")
    |> mes("When you fail to add a slot, the equipment")
    |> mes("will become broken and disappear.")
    |> mes("I try my best to succeed, but")
    |> mes("slotting is complicated work.")
    |> next()
    |> mes("[Leablem]")
    |> mes("Oh, there's an important thing that you need to be careful about.")
    |> mes("^FF0000Try not to carry two identical equipment items")
    |> mes("^FF0000with you when you add slots.")
    |> mes("^FF0000Otherwise, slots may be added to one of the randomly chosen items,")
    |> mes(
      "^FF0000and in the worst case, you may lose an item that is more valuable to you.^000000"
    )
    |> next()
    |> mes("[Leablem]")
    |> mes("I hope this information will be helpful to you.")
    |> mes("Thanks.")
    |> close()
  end
end
