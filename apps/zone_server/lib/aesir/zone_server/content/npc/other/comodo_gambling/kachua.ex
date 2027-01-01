defmodule Aesir.ZoneServer.Content.Npc.Other.ComodoGambling.Kachua do
  @moduledoc """
  Kachua trades equipment for 3 Carat Diamonds.

  ## Behavior

  - Checks carrying capacity and confirms the diamond is still present before taking it.
  - Takes one diamond before the category menu. Canceling does not refund it.
  - Awards one piece of equipment, with a second draw for rare prizes.

  ## Credits

  - Original from rAthena by Reddozen, Cypress and Zefris
  - Contributors: MasterOfMuppets, Lupus, ultramage, Paradox924X, L0ne_W0lf, Kisuka, Masao,
    Euphy and Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/comodo_gambling.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{map: "comodo", x: 219, y: 158, dir: 6, sprite: 91, name: "Kachua", scope: :shared}]

  @diamond 732

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes(
        "^3355FFWait a second! Right now, you're carrying too many items with you. Please come back after putting some of your things into Kafra Storage.^000000"
      )
      |> close()
    else
      invitation(ctx)
    end
  end

  defp invitation(ctx) do
    {ctx, choice} =
      ctx
      |> cutin("katsua01.bmp", 2)
      |> mes("[Kachua]")
      |> mes("Diamonds...!")
      |> mes("I simply can't get my mind off")
      |> mes("them! Ever since that man")
      |> mes("showed me that diamond,")
      |> mes("it's been all I think about!")
      |> next()
      |> select(["Would you like to have mine?", "Ah, what a shame..."])

    cond do
      choice == 2 ->
        ctx
        |> mes("[Kachua]")
        |> mes("Yes, I know...")
        |> mes("Even among everything")
        |> mes("in my collections, nothing")
        |> mes("compares to diamonds...")
        |> close2()
        |> cutin("katsua01.bmp", 255)

      count_item(ctx, @diamond) == 0 ->
        ctx
        |> cutin("katsua01.bmp", 255)
        |> cutin("katsua03.bmp", 2)
        |> mes("[Kachua]")
        |> mes("*piff*")
        |> mes("You don't have any diamonds!")
        |> mes("Don't even try to fool me!")
        |> close2()
        |> cutin("katsua03.bmp", 255)

      true ->
        confirm_trade(ctx)
    end
  end

  defp confirm_trade(ctx) do
    ctx =
      ctx
      |> mes("[Kachua]")
      |> mes("Are you sure you don't mind")
      |> mes("giving this to me? Thank you")
      |> mes("so much! I don't have much in")
      |> mes("the way of money, but i can give")
      |> mes("you something from one of my")
      |> mes("collections~")
      |> next()

    cond do
      max_weight(ctx) - weight(ctx) < 5500 ->
        ctx
        |> cutin("katsua01.bmp", 255)
        |> cutin("katsua03.bmp", 2)
        |> mes("[Kachua]")
        |> mes("Errr...")
        |> mes("You brought too many things.")
        |> mes("You can't receive this item now.")
        |> mes("You better reorganize your inventory and try again.")
        |> close2()
        |> cutin("katsua03.bmp", 255)

      count_item(ctx, @diamond) == 0 ->
        ctx
        |> logmes("Hack: Tried to bypass item check.")
        |> cutin("katsua01.bmp", 255)
        |> close()

      true ->
        exchange(ctx)
    end
  end

  defp exchange(ctx) do
    {ctx, category} =
      ctx
      |> delitem(@diamond, 1)
      |> mes("[Kachua]")
      |> mes("So what would")
      |> mes("you like to have?")
      |> next()
      |> select(["Weapon", "Armor", "Garment", "Helmet", "Shoes", "Shield"])

    case category do
      1 -> reward(ctx, weapon())
      2 -> reward(ctx, armor())
      3 -> reward(ctx, garment())
      4 -> reward(ctx, helmet())
      5 -> reward(ctx, shoes())
      6 -> reward(ctx, shield())
      _ -> ctx |> cutin("katsua01.bmp", 255) |> close()
    end
  end

  defp reward(ctx, item) do
    ctx
    |> give_item(item, 1)
    |> cutin("katsua01.bmp", 255)
    |> cutin("katsua02.bmp", 2)
    |> mes("[Kachua]")
    |> mes("Ah~ that Diamond is so beautiful.")
    |> mes("I wish I could repay you better.")
    |> close2()
    |> cutin("katsua02.bmp", 255)
  end

  defp weapon do
    case Enum.random(1..1000) do
      roll when roll in 1..200 -> 1201
      roll when roll in 201..300 -> 1101
      roll when roll in 301..400 -> 1601
      roll when roll in 401..500 -> 1116
      roll when roll in 501..600 -> 1250
      roll when roll in 601..700 -> 1301
      roll when roll in 701..800 -> 1701
      roll when roll in 801..850 -> 1504
      roll when roll in 851..900 -> 1604
      roll when roll in 901..910 -> 1108
      roll when roll in 911..920 -> 1163
      roll when roll in 921..930 -> rare_weapon()
      roll when roll in 931..960 -> 1522
      roll when roll in 961..970 -> 1608
      roll when roll in 971..980 -> 1408
      roll when roll in 981..990 -> 1452
      roll when roll in 991..1000 -> 1208
    end
  end

  defp rare_weapon do
    case Enum.random(1..85) do
      1 -> 1128
      2 -> 1120
      3 -> 1127
      4 -> 1158
      5 -> 1155
      6 -> 1220
      7 -> 1222
      8 -> 1253
      9 -> 1529
      10 -> 1251
      11 -> 1361
      12 -> 1258
      13 -> 1257
      14 -> 1256
      15 -> 1259
      16 -> 1260
      17 -> 1716
      18 -> 1715
      19 -> 1711
      20 -> 1702
      21 -> 1520
      22 -> 1610
      23 -> 1615
      24 -> 1602
      25 -> 1461
      26 -> 1402
      27 -> 1961
      28 -> 1957
      29 -> 1552
      30 -> 1551
      31 -> 1553
      32 -> 1554
      33 -> 1555
      34 -> 1556
      35 -> 1951
      36 -> 1959
      37 -> 1953
      38 -> 1955
      39 -> 1810
      40 -> 1910
      41 -> 1906
      42 -> 1902
      43 -> 1904
      44 -> 1912
      45 -> 1908
      46 -> 1808
      47 -> 1802
      48 -> 1812
      49 -> 1806
      50 -> 1804
      51 -> 1550
      52 -> 1246
      53 -> 1147
      roll when roll in 54..55 -> 1264
      roll when roll in 56..57 -> 1262
      roll when roll in 58..59 -> 1622
      60 -> 1723
      roll when roll in 61..62 -> 1965
      roll when roll in 63..64 -> 1966
      roll when roll in 65..66 -> 1967
      roll when roll in 67..68 -> 1968
      roll when roll in 69..70 -> 1914
      roll when roll in 71..72 -> 1915
      roll when roll in 73..74 -> 1916
      roll when roll in 75..76 -> 1917
      roll when roll in 77..78 -> 13004
      roll when roll in 79..80 -> 1307
      81 -> 1560
      82 -> 1618
      83 -> 1620
      roll when roll in 84..85 -> 1971
    end
  end

  defp armor do
    case Enum.random(1..500) do
      roll when roll in 1..50 -> 2301
      roll when roll in 51..100 -> 2302
      roll when roll in 101..150 -> 2303
      roll when roll in 151..200 -> 2304
      roll when roll in 201..250 -> 2305
      roll when roll in 251..299 -> 2301
      roll when roll in 300..302 -> rare_armor()
      roll when roll in 303..350 -> 2307
      roll when roll in 351..400 -> 2309
      401 -> 2322
      402 -> 2310
      roll when roll in 403..410 -> 2306
      roll when roll in 411..415 -> 2308
      roll when roll in 416..420 -> 2313
      roll when roll in 421..425 -> 2337
      roll when roll in 426..430 -> 2341
      roll when roll in 431..435 -> 2325
      roll when roll in 436..440 -> 2317
      roll when roll in 441..445 -> 2330
      roll when roll in 446..450 -> 2314
      roll when roll in 451..455 -> 2335
      roll when roll in 456..460 -> 2324
      roll when roll in 461..465 -> 2329
      roll when roll in 466..470 -> 2340
      roll when roll in 471..475 -> 2312
      roll when roll in 476..480 -> 2339
      roll when roll in 481..485 -> 2328
      roll when roll in 486..490 -> 2321
      roll when roll in 491..500 -> 2323
    end
  end

  defp rare_armor do
    case Enum.random(1..30) do
      roll when roll in 1..2 -> 2315
      roll when roll in 3..4 -> 2336
      roll when roll in 5..6 -> 2318
      roll when roll in 7..8 -> 2326
      roll when roll in 9..10 -> 2327
      roll when roll in 11..12 -> 2342
      roll when roll in 13..14 -> 2331
      roll when roll in 15..16 -> 2342
      roll when roll in 17..18 -> 2311
      roll when roll in 19..20 -> 2320
      roll when roll in 21..22 -> 2319
      roll when roll in 23..24 -> 2344
      roll when roll in 25..26 -> 2346
      roll when roll in 27..28 -> 2348
      roll when roll in 29..30 -> 2350
    end
  end

  defp garment do
    case Enum.random(1..500) do
      roll when roll in 1..100 -> 2503
      roll when roll in 101..200 -> 2505
      roll when roll in 201..203 -> rare_garment()
      roll when roll in 204..450 -> 2501
      roll when roll in 451..500 -> 2502
    end
  end

  defp rare_garment do
    case Enum.random(1..16) do
      roll when roll in 1..2 -> 2506
      roll when roll in 3..4 -> 2504
      roll when roll in 5..7 -> 2508
      roll when roll in 8..10 -> 2507
      11 -> 2513
      12 -> 2514
      13 -> 2523
      14 -> 2530
      15 -> 2509
      16 -> 2515
    end
  end

  defp helmet do
    case Enum.random(1..1000) do
      roll when roll in 1..100 -> 2226
      roll when roll in 101..200 -> 2211
      roll when roll in 201..299 -> 2209
      roll when roll in 300..303 -> rare_helmet()
      roll when roll in 304..400 -> 2220
      roll when roll in 401..500 -> 2232
      roll when roll in 501..600 -> 2216
      roll when roll in 601..700 -> 2230
      roll when roll in 701..800 -> 2224
      roll when roll in 801..900 -> 2222
      roll when roll in 901..905 -> 2228
      roll when roll in 906..910 -> 2252
      roll when roll in 911..915 -> 2227
      roll when roll in 916..920 -> 2221
      roll when roll in 921..925 -> 2299
      roll when roll in 926..930 -> 2236
      roll when roll in 931..935 -> 2275
      roll when roll in 936..940 -> 5015
      roll when roll in 941..945 -> 2215
      roll when roll in 946..950 -> 5092
      roll when roll in 951..1000 -> 2226
    end
  end

  defp rare_helmet do
    case Enum.random(1..93) do
      roll when roll in 1..2 -> 2251
      roll when roll in 3..4 -> 2285
      roll when roll in 5..6 -> 2255
      roll when roll in 7..8 -> 5045
      roll when roll in 9..10 -> 2233
      roll when roll in 11..12 -> 2231
      roll when roll in 13..14 -> 2217
      roll when roll in 15..16 -> 2206
      roll when roll in 17..18 -> 2246
      roll when roll in 19..20 -> 2261
      roll when roll in 21..22 -> 2287
      roll when roll in 23..24 -> 5012
      roll when roll in 25..26 -> 2244
      roll when roll in 27..28 -> 2213
      roll when roll in 29..30 -> 2248
      roll when roll in 31..32 -> 2223
      roll when roll in 33..34 -> 2247
      roll when roll in 35..36 -> 2245
      roll when roll in 37..38 -> 5003
      roll when roll in 39..40 -> 2225
      roll when roll in 41..42 -> 5017
      roll when roll in 43..44 -> 5030
      roll when roll in 45..46 -> 5035
      roll when roll in 47..48 -> 2250
      roll when roll in 49..50 -> 2277
      roll when roll in 51..52 -> 5011
      roll when roll in 53..54 -> 2290
      roll when roll in 55..56 -> 5010
      roll when roll in 57..59 -> 2259
      roll when roll in 60..61 -> 5008
      62 -> 2249
      roll when roll in 63..64 -> 2229
      65 -> 2258
      66 -> 2274
      67 -> 5019
      68 -> 2254
      69 -> 5007
      70 -> 5066
      71 -> 2235
      72 -> 2234
      73 -> 2256
      74 -> 5093
      75 -> 5072
      76 -> 5002
      roll when roll in 77..79 -> 5118
      roll when roll in 80..82 -> 5120
      roll when roll in 83..85 -> 5111
      roll when roll in 86..88 -> 5116
      roll when roll in 89..91 -> 5119
      roll when roll in 92..93 -> 5141
    end
  end

  defp shoes do
    case Enum.random(1..500) do
      roll when roll in 1..200 -> 2401
      roll when roll in 201..299 -> 2408
      roll when roll in 300..302 -> rare_shoes()
      roll when roll in 303..350 -> 2411
      roll when roll in 351..400 -> 2403
      roll when roll in 401..450 -> 2405
      roll when roll in 451..475 -> 2409
      roll when roll in 476..500 -> 2402
    end
  end

  defp rare_shoes do
    case Enum.random(1..10) do
      roll when roll in 1..2 -> 2406
      roll when roll in 3..4 -> 2412
      roll when roll in 5..7 -> 2404
      roll when roll in 8..10 -> 2407
    end
  end

  defp shield do
    case Enum.random(1..500) do
      roll when roll in 1..200 -> 2101
      roll when roll in 201..204 -> rare_shield()
      roll when roll in 205..300 -> 2103
      roll when roll in 301..400 -> 2107
      roll when roll in 401..480 -> 2105
      roll when roll in 481..500 -> 2108
    end
  end

  defp rare_shield do
    case Enum.random(1..10) do
      roll when roll in 1..2 -> 2104
      roll when roll in 3..4 -> 2106
      roll when roll in 5..6 -> 2102
      roll when roll in 7..8 -> 2111
      roll when roll in 9..10 -> 2109
    end
  end
end
