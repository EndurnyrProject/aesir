defmodule Aesir.ZoneServer.Content.Npc.PreRe.Merchants.AmmoBoxes.MagazineDealerKennyMdk do
  @moduledoc """
  Dealer who packs bullets into magazines for Gunslingers.

  ## Behavior

  - Serves only Gunslingers and sends everyone else away.
  - Packs 500 bullets of one of eight kinds into a pack or cartridge for 500 zeny, up to 50 at a
    time.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - ultramage
    - Lupus
    - Kisuka
    - Masao
    - Euphy
    - Capuche
    - Limestone

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - A negative amount is refused like 0, the lowest value the original `input` can store.
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "que_ng",
        x: 187,
        y: 149,
        dir: 3,
        sprite: 83,
        name: "Magazine Dealer Kenny",
        scope: :pre_renewal,
        unique_name: "mdk"
      },
      %{
        map: "izlude",
        x: 171,
        y: 127,
        dir: 3,
        sprite: 83,
        name: "Magazine Dealer Kenny",
        scope: :pre_renewal,
        unique_name: "Magazine Dealer Kenny#iz"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInsertplural
  alias Aesir.ZoneServer.Script.Rathena

  @bullets_per_pack 500
  @pack_price 500

  @impl true
  def on_talk(ctx) do
    ctx = mes(ctx, "[Kenny]")

    if base_class(ctx) == :gunslinger,
      do: choose_pack(ctx),
      else: turn_away(ctx)
  end

  defp choose_pack(ctx) do
    {ctx, choice} =
      ctx
      |> mes("Welcome to my Magazine Shop.")
      |> mes("As you may know, large numbers")
      |> mes("of bullets can be carried more")
      |> mes("easily when they're in Magazines. Now, can I interest you in")
      |> mes("anything in particular?")
      |> next()
      |> select([
        "Wind Sphere Pack",
        "Shadow Sphere Pack",
        "Poison Sphere Pack",
        "Water Sphere Pack",
        "Fire Sphere Pack",
        "Cartridge",
        "Blood Cartridge",
        "Silver Cartridge",
        "Cancel"
      ])

    case choice do
      1 -> offer_pack(ctx, 13_204, 12_144)
      2 -> offer_pack(ctx, 13_206, 12_145)
      3 -> offer_pack(ctx, 13_205, 12_146)
      4 -> offer_pack(ctx, 13_207, 12_147)
      5 -> offer_pack(ctx, 13_203, 12_148)
      6 -> offer_pack(ctx, 13_200, 12_149)
      7 -> offer_pack(ctx, 13_202, 12_150)
      8 -> offer_pack(ctx, 13_201, 12_151)
      9 -> invite_back(ctx)
      _ -> ctx
    end
  end

  defp offer_pack(ctx, bullet, pack) do
    {ctx, bullets} =
      FInsertplural.call(ctx, [@bullets_per_pack, Rathena.getitemname(bullet)])

    pack_name = Rathena.getitemname(pack)

    {ctx, amount} =
      ctx
      |> mes("[Kenny]")
      |> mes("Now, you can trade")
      |> mes(bullets)
      |> mes("and #{@pack_price} zeny for 1 #{pack_name}, so make sure")
      |> mes("you have sufficient bullets")
      |> mes("and zeny for this exchange.")
      |> next()
      |> mes("[Kenny]")
      |> mes("You can exchange #{bullets} and #{@pack_price} zeny")
      |> mes("with 1 #{pack_name}.")
      |> next()
      |> mes("[Kenny]")
      |> mes("Remember that I can't give")
      |> mes("you more than 50 Magazines")
      |> mes("at a time. Now please enter")
      |> mes("the number of Magazines you")
      |> mes("want to receive. If you want to cancel, then just enter ''0.''")
      |> next()
      |> input(:int)

    ctx
    |> mes("[Kenny]")
    |> exchange_bullets(bullet, pack, amount)
    |> close()
  end

  defp exchange_bullets(ctx, _bullet, _pack, amount) when amount not in 1..50 do
    ctx
    |> mes("Hey, I can't give you")
    |> mes("that many Magazines.")
    |> mes("Please try again, and")
    |> mes("enter a number no")
    |> mes("greater than 50.")
  end

  defp exchange_bullets(ctx, bullet, pack, amount) do
    cond do
      count_item(ctx, bullet) < @bullets_per_pack * amount ->
        ctx
        |> mes("Sorry, but you don't")
        |> mes("have enough bullets for")
        |> mes("this Magazine exchange.")
        |> mes("Maybe you should double")
        |> mes("check your Inventory, and")
        |> mes("then come back to me later.")

      zeny(ctx) < @pack_price * amount ->
        ctx
        |> mes("Sorry, but you don't")
        |> mes("have enough zeny for")
        |> mes("this Magazine exchange.")
        |> mes("Come back to my shop")
        |> mes("after you've saved up")
        |> mes("some more money.")

      checkweight(ctx, [{pack, amount}]) == 0 ->
        ctx
        |> mes("Hey, you've got a lot")
        |> mes("of junk crammed in your")
        |> mes("Inventory. Free up some")
        |> mes("space, and then come back")
        |> mes("and trade your bullets for")
        |> mes("some Magazines later, okay?")

      true ->
        ctx
        |> mes("Alright, here are")
        |> mes("your Magazines. Thanks")
        |> mes("for visiting my shop, and")
        |> mes("I hope that you use all")
        |> mes("of your ammo wisely.")
        |> pay_zeny(@pack_price * amount)
        |> delitem(bullet, @bullets_per_pack * amount)
        |> give_item(pack, amount)
    end
  end

  defp invite_back(ctx) do
    ctx
    |> mes("[Kenny]")
    |> mes("Well, if you ever find")
    |> mes("that you have too many")
    |> mes("bullets, come and see me.")
    |> mes("It's a smart idea to store")
    |> mes("bullets with my Magazines.")
    |> close()
  end

  defp turn_away(ctx) do
    ctx
    |> mes("Welcome to my shop.")
    |> mes("Here, I provide Magazines")
    |> mes("and Cartridges for Gunslingers.")
    |> mes("Sorry, but it doesn't look like")
    |> mes("my services would be of any")
    |> mes("use to you, adventurer.")
    |> next()
    |> mes("[Kenny]")
    |> mes("Eh, but if you happen to")
    |> mes("know any Gunslingers, send")
    |> mes("them my way. You can never")
    |> mes("have too many bullets.")
    |> close()
  end
end
