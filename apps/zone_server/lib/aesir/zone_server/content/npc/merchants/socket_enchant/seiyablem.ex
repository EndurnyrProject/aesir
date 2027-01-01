defmodule Aesir.ZoneServer.Content.Npc.Merchants.SocketEnchant.Seiyablem do
  @moduledoc """
  Slot engineer who adds a slot to common weapons and armor.

  ## Behavior

  - Turns away anyone without room for one more item.
  - Sorts equipment into C, B, A and S Class. The class decides the fee, the materials and the odds
    of the attempt, which `FuncSocket` carries out.
  - Explains that only one copy of the equipment should be carried, since he takes any of them.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Dev Team
    - Lupus
    - Toms
    - Evera
    - SinSloth
    - ultramage
    - L0ne_W0lf
    - Samuray22
    - Kisuka
    - Gepard
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/socket_enchant.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{name: "Seiyablem", scope: :shared, unique_name: "SocketEnchant", hidden_name: "dummy"},
      %{
        map: "payon",
        x: 140,
        y: 151,
        dir: 5,
        sprite: 84,
        name: "Seiyablem",
        scope: :shared,
        unique_name: "Seiyablem#pay"
      },
      %{
        map: "lhz_in02",
        x: 281,
        y: 35,
        dir: 5,
        sprite: 84,
        name: "Seiyablem",
        scope: :shared,
        unique_name: "Seiyablem#lhz"
      },
      %{
        map: "prt_in",
        x: 33,
        y: 70,
        dir: 5,
        sprite: 84,
        name: "Seiyablem",
        scope: :shared,
        unique_name: "Seiyablem#prt"
      },
      %{
        map: "morocc",
        x: 51,
        y: 41,
        dir: 4,
        sprite: 84,
        name: "Seiyablem",
        scope: :shared,
        unique_name: "Seiyablem#moc"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FuncSocket

  # Menu label, then the `FuncSocket.call/2` arguments: item, slotted item, exclusive roll bounds,
  # fee in thousands of zeny, and one or two material and amount pairs.
  @c_class_weapons [
    {"Trident", [1460, 1461, 40, 66, 200, 1010, 10]},
    {"Rope", [1950, 1951, 40, 66, 200, 1010, 10]},
    {"Violin", [1901, 1902, 40, 66, 200, 1010, 10]}
  ]

  @b_class_weapons [
    {"Chain", [1519, 1520, 40, 61, 300, 1010, 10]},
    {"Gladius", [1219, 1220, 40, 61, 300, 984, 1, 999, 5]},
    {"Gakkung Bow", [1714, 1716, 40, 61, 300, 984, 2, 999, 5]},
    {"Pike", [1407, 1408, 40, 61, 200, 1010, 10]},
    {"Haedonggum", [1123, 1128, 40, 61, 300, 984, 2, 999, 5]},
    {"Lute", [1905, 1906, 40, 61, 300, 1011, 10]},
    {"Wire", [1954, 1955, 40, 61, 300, 1011, 10]},
    {"Waghnakh", [1801, 1802, 40, 61, 300, 1010, 10]},
    {"Arbalest Bow", [1713, 1715, 40, 61, 300, 984, 2, 999, 5]}
  ]

  @a_class_weapons [
    {"Hunter Bow", [1718, 1726, 40, 61, 500, 984, 2, 999, 10]},
    {"Survivor's Rod(INT)", [1619, 1620, 40, 61, 500, 984, 5, 999, 10]},
    {"Zweihander", [1168, 1171, 40, 61, 800, 984, 5, 999, 10]},
    {"Flamberge", [1129, 1149, 40, 61, 500, 984, 2, 999, 10]},
    {"Infiltrator", [1261, 1266, 40, 61, 700, 984, 5, 999, 10]},
    {"Ballista", [1722, 1727, 40, 61, 500, 984, 5, 999, 10]},
    {"Stunner", [1522, 1532, 40, 61, 500, 984, 2, 999, 10]},
    {"Berserk", [1814, 1816, 40, 61, 500, 984, 5, 999, 10]},
    # The official dialogue asks for 5 Oridecon here but takes 2.
    {"Claymore", [1163, 1172, 40, 61, 500, 984, 2, 999, 10]}
  ]

  @s_class_weapons [
    {"Gungnir", [1413, 1418, 40, 51, 1000, 984, 5, 999, 10]},
    {"Poison Knife", [1239, 13016, 40, 51, 1000, 984, 5, 999, 10]},
    {"Ice Pick", [1230, 13017, 40, 51, 2000, 984, 5, 999, 10]},
    {"Sucsamad", [1236, 13018, 40, 51, 1000, 984, 5, 999, 10]},
    {"Ginnungagap", [13002, 13019, 40, 51, 1000, 984, 5, 999, 10]},
    {"Cutlas", [1135, 13400, 40, 51, 1000, 984, 5, 999, 10]},
    {"Crescent Scythe", [1466, 1476, 40, 51, 1000, 984, 5, 999, 10]},
    {"Survivor's Rod(DEX)", [1617, 1618, 40, 51, 2000, 984, 5, 999, 10]}
  ]

  @c_class_armors [
    {"Mantle", [2307, 2308, 40, 66, 200, 999, 3]},
    {"Coat", [2309, 2310, 40, 66, 200, 999, 3]},
    {"Circlet", [2232, 2233, 40, 66, 200, 999, 3]},
    {"Biretta", [2216, 2217, 40, 66, 200, 999, 3]}
  ]

  @b_class_armors [
    {"Mirror Shield", [2107, 2108, 40, 61, 250, 999, 5]},
    {"Chain Mail", [2314, 2315, 40, 61, 250, 999, 5]},
    {"Saint Robe", [2325, 2326, 40, 61, 300, 999, 5]},
    {"Silk Robe", [2321, 2322, 40, 61, 300, 999, 5]},
    {"Boots", [2405, 2406, 40, 61, 300, 999, 5]},
    {"Shoes", [2403, 2404, 40, 61, 300, 999, 5]},
    {"Muffler", [2503, 2504, 40, 61, 300, 999, 5]},
    {"Guard", [2101, 2102, 40, 61, 300, 999, 5]},
    {"Buckler", [2103, 2104, 40, 61, 300, 999, 5]},
    {"Shield", [2105, 2106, 40, 61, 250, 999, 5]},
    {"Bongun Hat", [5046, 5168, 40, 61, 250, 999, 5]}
  ]

  @a_class_armors [
    {"Gemmed Sallet", [2230, 2231, 40, 61, 400, 985, 1]},
    {"Bucket Hat", [5114, 5120, 40, 61, 400, 985, 1]},
    {"Memory Book", [2109, 2121, 40, 61, 400, 985, 1]},
    {"Tights", [2330, 2331, 40, 61, 400, 985, 1]},
    {"Legion Plate Armor", [2341, 2342, 40, 61, 400, 985, 1]},
    {"Full Plate", [2316, 2317, 40, 61, 400, 985, 1]},
    {"Thief Clothes", [2335, 2336, 40, 61, 400, 985, 1]},
    {"Greaves", [2411, 2412, 40, 61, 400, 985, 1]},
    {"Coif", [5092, 5093, 40, 61, 400, 985, 1]},
    {"Manteau", [2505, 2506, 40, 61, 400, 985, 1]},
    {"Helm", [2228, 2229, 40, 61, 400, 985, 1]},
    {"Ninja Suit", [2337, 2359, 40, 61, 400, 985, 1]},
    {"Orc Helm", [2299, 5157, 40, 61, 400, 985, 1]},
    {"Ancient Cape", [2507, 2525, 40, 61, 400, 985, 1]},
    {"Monk Hat", [2251, 5158, 40, 61, 400, 985, 1]},
    {"Golden Gear", [2246, 5159, 40, 61, 400, 985, 1]},
    {"Brooch", [2605, 2625, 40, 61, 400, 985, 1]},
    {"Munak Hat", [2264, 5167, 40, 61, 300, 985, 1]}
  ]

  @s_class_armors [
    {"Majestic Goat", [2256, 5160, 40, 51, 2000, 985, 2]},
    {"Spiky Band", [2258, 5161, 40, 51, 2000, 985, 2]},
    {"Bone Helm", [5017, 5162, 40, 51, 2000, 985, 2]},
    {"Corsair", [5019, 5163, 40, 51, 2000, 985, 2]},
    {"Crown", [2235, 5165, 40, 51, 2000, 985, 2]},
    {"Tiara", [2234, 5164, 40, 51, 2000, 985, 2]},
    {"Sphinx Hat", [5053, 5166, 40, 51, 1000, 985, 2]},
    {"Robe of Cast", [2343, 2360, 40, 51, 1000, 985, 2]},
    {"Earring", [2602, 2622, 40, 51, 1000, 985, 2]},
    {"Ring", [2601, 2621, 40, 51, 1000, 985, 2]},
    {"Bow Thimble", [2619, 2671, 40, 51, 1000, 985, 2]}
  ]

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
      |> mes("[Seiyablem]")
      |> mes("I'm an engineer that specializes in adding Slots to normal Weapons and Armor.")
      |> mes(
        "My service fee, the required materials and the chance of success all depend on the specific item I'm working on."
      )
      |> next()
      |> mes("[Seiyablem]")
      |> mes("Adding Slots may seem simple, but it's far more complicated than it looks.")
      |> mes("If you're interested in my service, let me know.")
      |> next()
      |> select(["Add Slot to Weapon", "Add Slot to Armor", "Slot Attempt Info", "Cancel"])

    case choice do
      1 -> weapons(ctx)
      2 -> armors(ctx)
      3 -> slot_information(ctx)
      4 -> farewell(ctx)
      _ -> ctx
    end
  end

  defp weapons(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Seiyablem]")
      |> mes("You want to add a Slot to a weapon?")
      |> mes(
        "I categorize weapons by their difficulty in adding a Slot, C Class being easiest and S Class the most difficult."
      )
      |> mes("Which class would you like to try?")
      |> next()
      |> select(["C Class", "B Class", "A Class", "S Class"])

    case choice do
      1 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("C Class, eh?")
        |> mes(
          "Now, I can only upgrade certain equipment in that class, so please choose one of the following items, so we can try to add a Slot to it."
        )
        |> offer(@c_class_weapons)

      2 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("B Class?")
        |> mes("Alright, this is the average equipment category.")
        |> mes("Please choose the weapon to which you'd like me to try to add a Slot.")
        |> offer(@b_class_weapons)

      3 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("Ooh, A Class.")
        |> mes("This is some high risk territory!")
        |> mes("Alright, which weapon would you like me to try adding a Slot?")
        |> offer(@a_class_weapons)

      4 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("Whoa, whoa, whoa...")
        |> mes("S class? Alright...")
        |> mes("It'd be a near miracle if I can actually pull this off.")
        |> mes("Okay... Which weapon shall we try adding a Slot to?")
        |> offer(@s_class_weapons)

      _ ->
        ctx
    end
  end

  defp armors(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Seiyablem]")
      |> mes("Armor, you said?")
      |> mes("Sure, no problem.")
      |> mes("Armor is divided into 4 different classes, depending on the work difficulty.")
      |> mes("C Class is the easiest one, and S Class he hardest one.")
      |> mes("Which class would you like to try?")
      |> next()
      |> select(["C Class", "B Class", "A Class", "S Class"])

    case choice do
      1 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("C Class Armor, eh?")
        |> mes("Sounds reasonable.")
        |> mes("Which armor would you like to try adding a Slot?")
        |> offer(@c_class_armors)

      2 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("You have chosen average B Class.")
        |> mes("So, what kind of armor do you have?")
        |> offer(@b_class_armors)

      3 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("Ooh, A Class.")
        |> mes("This is some high risk territory!")
        |> mes("Alright, which armor would you like me to try adding a Slot?")
        |> offer(@a_class_armors)

      4 ->
        ctx
        |> mes("[Seiyablem]")
        |> mes("Um... S Class?")
        |> mes("You sure about this?")
        |> mes(
          "Alright... Let me know the Armor to which you'd like to add a Slot, and I'll tell what I need to try it."
        )
        |> offer(@s_class_armors)

      _ ->
        ctx
    end
  end

  defp offer(ctx, equipment) do
    {labels, offers} = Enum.unzip(equipment)
    {ctx, choice} = ctx |> next() |> select(labels)

    case Enum.at(offers, choice - 1) do
      nil -> ctx
      args -> FuncSocket.call(ctx, args)
    end
  end

  defp slot_information(ctx) do
    ctx
    |> mes("[Seiyablem]")
    |> mes("Well, I haven't really refined the art of Slot Addition.")
    |> mes(
      "It's so complicated that I'd be lying if I told you that I knew every factor that affected the process."
    )
    |> mes("Still, I do notice a few trends...")
    |> next()
    |> mes("[Seiyablem]")
    |> mes(
      "In some towns, Slot addition attempts are more successful for equipment with fewer upgrades."
    )
    |> mes("In other towns, the opposite is true.")
    |> mes("isn't that really peculiar?")
    |> next()
    |> mes("[Seiyablem]")
    |> mes("Oh, there's also something really important that you should know.")
    |> mes(
      "If you ask me to add a Slot to something, make sure that you don't have multiples of it in your inventory."
    )
    |> next()
    |> mes("[Seiyablem]")
    |> mes(
      "Here's an example: if you have a +7 Manteau and a normal Manteau in your inventory, then I will randomly pick one of them for my Slot Addition attempt."
    )
    |> mes("Just remember to be careful.")
    |> next()
    |> mes("[Seiyablem]")
    |> mes(
      "Again, ^FF0000only carry one of the equipment to which you want me to add a Slot^000000."
    )
    |> mes(
      "All other equipment with the same name should be placed in your Kafra Storage, got it?"
    )
    |> close()
  end

  defp farewell(ctx) do
    ctx
    |> mes("[Seiyablem]")
    |> mes("Take it easy, adventurer.")
    |> mes(
      "If you ever want to try adding a Slot to some of your equipment, come back and let me know."
    )
    |> mes("Seeya~")
    |> close()
  end
end
