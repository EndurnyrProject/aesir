defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.NineTailsKitsuneMan do
  @moduledoc """
  A fox in human form who wants to bring his wife back to life.

  ## Behavior

  - Explains the Fox Resurrection spell to players without enough Nine Tails.
  - Trades a Kitsune Mask for 999 Nine Tails.
  - Vanishes when the trade is refused and leaves a Nine Tail monster in the dungeon.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Dj-Yhn
    - Qwadrat
    - Lupus
    - Evera
    - KarLaeda
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "pay_dun03",
        x: 48,
        y: 84,
        dir: 4,
        sprite: 762,
        name: "Nine Tails",
        scope: :shared,
        unique_name: "Nine Tails#Kitsune Man"
      }
    ]

  @den_cells [
    {118, 66},
    {103, 194},
    {116, 50},
    {49, 94},
    {232, 232},
    {245, 86},
    {217, 133},
    {50, 157},
    {245, 60},
    {220, 77},
    {198, 62},
    {158, 41},
    {57, 210},
    {251, 207},
    {86, 130},
    {216, 233},
    {192, 245},
    {117, 234},
    {144, 255},
    {190, 216},
    {63, 66},
    {247, 183},
    {37, 225},
    {247, 118},
    {154, 130}
  ]

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> leave_monster({48, 83})
    |> disablenpc("Nine Tails#Kitsune Man")
  end

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      checkweight(ctx, [{1201, 1}]) == 0 ->
        ctx
        |> mes("- Wait a moment! -")
        |> mes("- Currently you are carrying -")
        |> mes("- too many items with you. -")
        |> mes("- Please come back after -")
        |> mes("- you put some items into Kafra Storage. -")
        |> close()

      count_item(ctx, 1022) > 998 ->
        offer_trade(ctx)

      true ->
        ask_for_tails(ctx)
    end
  end

  defp offer_trade(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Nine Tails]")
      |> mes(
        "Oh! You finally brought what I've asked, human. Okay, now I can bring her back to life!"
      )
      |> next()
      |> select(["Give items", "Cancel"])

    if choice == 1, do: trade_tails(ctx), else: vanish(ctx)
  end

  defp trade_tails(ctx) do
    ctx
    |> delitem(1022, 999)
    |> give_item(5069, 1)
    |> mes("[Nine Tails]")
    |> mes("Now...")
    |> mes("Take this")
    |> mes("and get out")
    |> mes("of my sight~!")
    |> close()
  end

  defp vanish(ctx) do
    ctx
    |> close2()
    |> leave_monster(Enum.random(@den_cells))
    |> specialeffect(:blastminebomb)
    |> disablenpc("Nine Tails#Kitsune Man")
  end

  defp ask_for_tails(ctx) do
    ctx
    |> mes("[Nine Tails]")
    |> mes("......Errr?")
    |> mes("Now why am I in human form again?")
    |> next()
    |> mes("[Nine Tails]")
    |> mes("I guess... I need to practice transformation more often. *Sigh*")
    |> next()
    |> mes("[Nine Tails]")
    |> mes(
      "Anyway, I've got a bone to pick with you humans. You're an aggressive and greedy race, always killing things and taking stuff. And despite all the hunting, you never seem to be satisfied."
    )
    |> next()
    |> mes("[Nine Tails]")
    |> mes(
      "You always intrude our territory to slay us foxes for our nice, soft fur. But it's not only us you harass. The Sohees always complain that you barbaric humans keep stealing their clothing!"
    )
    |> next()
    |> mes("[Nine Tails]")
    |> mes(
      "My wife was killed as a victim of human greed, probably skinned for her fabulous pelt..."
    )
    |> next()
    |> mes("[Nine Tails]")
    |> mes(
      "All I want is to bring her back to life, no matter what the cost. That's why I'm swallowing my pride and asking you for help."
    )
    |> next()
    |> mes("[Nine Tails]")
    |> mes("I need...")
    |> mes("^0000FF999^000000 ^FF0000Nine Tail^000000")
    |> mes("in order to cast the Fox Resurrection spell.")
    |> next()
    |> mes("[Nine Tails]")
    |> mes("I know how you humans think...")
    |> mes("You want some sort of reward for whatever mayhem you cause. Alright then...")
    |> next()
    |> mes("[Nine Tails]")
    |> mes(
      "I will give you this ^0000FFKitsune Mask^000000 if you bring me what I asked. How does that sound? Remember, ^0000FF999 ^FF0000Nine Tail^000000."
    )
    |> close()
  end

  defp leave_monster(ctx, cell) do
    ctx
    |> set_npc_var_of("MyMobs2", "SpawnManager#Kitsune", 1)
    |> summon_mob(
      mob_id: 1180,
      map: "pay_dun03",
      at: cell,
      name: "Nine Tail",
      event: "SpawnManager#Kitsune::OnMyMobDead2"
    )
  end
end
