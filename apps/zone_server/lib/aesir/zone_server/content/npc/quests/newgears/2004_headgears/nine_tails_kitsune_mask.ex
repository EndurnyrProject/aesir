defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.NineTailsKitsuneMask do
  @moduledoc """
  A yelping fox that can turn into the human who trades the Kitsune Mask.

  ## Behavior

  - Yelps at players who come close and waits for a nod or a shake of the head.
  - Turns into its human form after a nod.
  - Vanishes after a shake of the head and leaves a Nine Tail monster in the dungeon.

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
        sprite: 1180,
        name: "Nine Tails",
        scope: :shared,
        unique_name: "Nine Tails#Kitsune Mask",
        trigger: {1, 1}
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
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Nine Tails#Kitsune Mask")

  def on_event("OnTouch_", ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Nine Tails]")
      |> mes("Yelp! Yelp yelp!")
      |> mes("Yelp! Yelp yelp!")
      |> next()
      |> select(["Shake head", "Nod head"])

    if choice == 1, do: flee(ctx), else: become_human(ctx)
  end

  @impl true
  def on_talk(ctx), do: ctx

  defp flee(ctx) do
    ctx
    |> mes("[Nine Tails]")
    |> mes("Yelp! Yelp yelp!")
    |> close2()
    |> set_npc_var_of("MyMobs1", "SpawnManager#Kitsune", 1)
    |> summon_mob(
      mob_id: 1180,
      map: "pay_dun03",
      at: Enum.random(@den_cells),
      name: "Nine Tail",
      event: "SpawnManager#Kitsune::OnMyMobDead"
    )
    |> specialeffect(:flasher)
    |> disablenpc("Nine Tails#Kitsune Mask")
  end

  defp become_human(ctx) do
    ctx
    |> close2()
    |> specialeffect(:flasher)
    |> disablenpc("Nine Tails#Kitsune Mask")
    |> enablenpc("Nine Tails#Kitsune Man")
  end
end
