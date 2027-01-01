defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Spawnmanager do
  @moduledoc """
  Brings the Nine Tails of the Kitsune Mask quest back when its monster dies.

  ## Behavior

  - The human form returns after the monster the fox left behind is killed.
  - The fox returns after the monster the human form left behind is killed.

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
        sprite: -1,
        name: "SpawnManager",
        scope: :shared,
        unique_name: "SpawnManager#Kitsune"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: reset_counts(ctx)

  def on_event("OnMyMobDead", ctx),
    do: count_death(ctx, "MyMobs1", "Nine Tails#Kitsune Man")

  def on_event("OnMyMobDead2", ctx),
    do: count_death(ctx, "MyMobs2", "Nine Tails#Kitsune Mask")

  @impl true
  def on_talk(ctx), do: reset_counts(ctx)

  defp reset_counts(ctx), do: ctx |> set_npc_var("MyMobs1", 1) |> set_npc_var("MyMobs2", 1)

  defp count_death(ctx, counter, returning_npc) do
    remaining = get_npc_var(ctx, counter, 0) - 1
    ctx = set_npc_var(ctx, counter, remaining)

    if remaining < 1, do: enablenpc(ctx, returning_npc), else: ctx
  end
end
