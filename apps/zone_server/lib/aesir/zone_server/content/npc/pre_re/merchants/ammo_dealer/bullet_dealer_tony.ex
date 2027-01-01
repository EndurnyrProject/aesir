defmodule Aesir.ZoneServer.Content.Npc.PreRe.Merchants.AmmoDealer.BulletDealerTony do
  @moduledoc """
  Dealer who makes elemental bullets for Gunslingers.

  ## Behavior

  - Serves only Gunslingers and sends everyone else away.
  - Makes sets of 30 Poison, Flare, Lighting, Blind or Freezing Spheres, up to 500 sets at a time,
    each for 1 Phracon, 1 Emveretarcon and the sphere's own material.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Playtester
    - Paradox924X
    - Legionaire
    - Lupus
    - Kisuka
    - Masao
    - Euphy
    - Capuche
    - Limestone

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "alberta",
        x: 118,
        y: 160,
        dir: 3,
        sprite: 86,
        name: "Bullet Dealer Tony",
        scope: :pre_renewal,
        unique_name: "bdt",
        hidden_name: "alb"
      },
      %{
        map: "que_ng",
        x: 187,
        y: 156,
        dir: 3,
        sprite: 86,
        name: "Bullet Dealer Tony",
        scope: :pre_renewal,
        unique_name: "Bullet Dealer Tony#ng"
      },
      %{
        map: "izlude",
        x: 171,
        y: 133,
        dir: 3,
        sprite: 86,
        name: "Bullet Dealer Tony",
        scope: :pre_renewal,
        unique_name: "Bullet Dealer Tony#iz"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInsertplural
  alias Aesir.ZoneServer.Script.Rathena

  @phracon 1010
  @emveretarcon 1011
  @bullets_per_set 30

  @impl true
  def on_talk(ctx) do
    ctx = mes(ctx, "[Tony]")

    if base_class(ctx) == :gunslinger,
      do: choose_bullet(ctx),
      else: turn_away(ctx)
  end

  defp choose_bullet(ctx) do
    {ctx, choice} =
      ctx
      |> mes("I'm Tony, the Bullet Dealer.")
      |> mes("Come to me whenever you're")
      |> mes("short on ammo. Just bring me")
      |> mes("the materials, and I'll make")
      |> mes("you the bullets you need.")
      |> next()
      |> select([
        "Poison Sphere",
        "Flare Sphere",
        "Lighting Sphere",
        "Blind Sphere",
        "Freezing Sphere",
        "Cancel"
      ])

    case choice do
      1 -> offer_bullets(ctx, 13_205, {937, 10})
      2 -> offer_bullets(ctx, 13_203, {7097, 2})
      3 -> offer_bullets(ctx, 13_204, {7053, 3})
      4 -> offer_bullets(ctx, 13_206, {1024, 5})
      5 -> offer_bullets(ctx, 13_207, {7054, 2})
      6 -> invite_back(ctx)
      _ -> ctx
    end
  end

  defp offer_bullets(ctx, bullet, {material, per_set} = requirement) do
    {ctx, bullets} = FInsertplural.call(ctx, [@bullets_per_set, Rathena.getitemname(bullet)])
    {ctx, materials} = FInsertplural.call(ctx, [per_set, Rathena.getitemname(material)])

    {ctx, sets} =
      ctx
      |> mes("[Tony]")
      |> mes("For every set of")
      |> mes("#{bullets},")
      |> mes("you must give me")
      |> mes("1 Emveretarcon,")
      |> mes("1 Phracon, and")
      |> mes("#{materials}.")
      |> next()
      |> mes("[Tony]")
      |> mes("Remember that I can give")
      |> mes("a maximum of 500 sets of")
      |> mes("30 bullets at a time. Please")
      |> mes("enter the number of bullet sets")
      |> mes("that you'd like. If you want to")
      |> mes("cancel, then just enter ''0.''")
      |> next()
      |> input(:int)

    ctx
    |> mes("[Tony]")
    |> exchange_materials(bullet, requirement, sets)
    |> close()
  end

  defp exchange_materials(ctx, _bullet, _requirement, sets) when sets not in 1..500 do
    ctx
    |> mes("Hey, I can't give you")
    |> mes("that many bullets. Don't")
    |> mes("forget to enter a number")
    |> mes("that's no higher than 500")
    |> mes("if you want to trade your")
    |> mes("items for some bullets.")
  end

  defp exchange_materials(ctx, bullet, {material, per_set}, sets) do
    cond do
      count_item(ctx, @phracon) < sets or count_item(ctx, @emveretarcon) < sets or
          count_item(ctx, material) < sets * per_set ->
        ctx
        |> mes("Huh. It looks like you")
        |> mes("don't have enough materials")
        |> mes("for that many bullets. Well,")
        |> mes("it's no problem. Just come")
        |> mes("back after gathering everything")
        |> mes("that you need, okay?")

      checkweight(ctx, [{bullet, sets * @bullets_per_set}]) == 0 ->
        ctx
        |> mes("Eh? Your Inventory doesn't")
        |> mes("have enough space for this")
        |> mes("many bullets. Come back later")
        |> mes("after you make more space")
        |> mes("available. Try putting some of")
        |> mes("your things into Kafra Storage.")

      true ->
        ctx
        |> mes("Great, everything seems")
        |> mes("to be in order. Let me take")
        |> mes("these materials, and here are")
        |> mes("your bullets. It's a pleasure")
        |> mes("to do business with you~")
        |> delitem(@phracon, sets)
        |> delitem(@emveretarcon, sets)
        |> delitem(material, sets * per_set)
        |> give_item(bullet, sets * @bullets_per_set)
    end
  end

  defp invite_back(ctx) do
    ctx
    |> mes("[Tony]")
    |> mes("Changed your mind?")
    |> mes("Well, if you ever need")
    |> mes("any bullets, I'll be right")
    |> mes("here. Come back whenever")
    |> mes("you think you'll need more")
    |> mes("ammunition, Gunslinger.")
    |> close()
  end

  defp turn_away(ctx) do
    ctx
    |> mes("Hey, I'm Tony. I'm in")
    |> mes("charge of distributing")
    |> mes("and making bullets for")
    |> mes("Gunslingers. It's just")
    |> mes("how our guild likes")
    |> mes("to do things.")
    |> next()
    |> mes("[Tony]")
    |> mes("I'm sorry if you came")
    |> mes("here to buy some bullets.")
    |> mes("I can only do business with")
    |> mes("fully fledged Gunslingers.")
    |> close()
  end
end
