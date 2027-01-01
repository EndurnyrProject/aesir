defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Poe do
  @moduledoc """
  The door to Prince Poe's room.

  ## Behavior

  - Takes the player into the room.
  - Ahrum is shown inside while the player still has to witness his quarrel with Poe.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Euphy
    - Capuche
    - zackdreaver

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "prt_castle",
        x: 348,
        y: 271,
        dir: 0,
        sprite: 45,
        name: "",
        scope: :pre_renewal,
        unique_name: "#poe",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: open_door(ctx)

  @impl true
  def on_talk(ctx), do: open_door(ctx)

  defp open_door(ctx), do: ctx |> show_ahrum() |> warp("prt_castle", 390, 208)

  defp show_ahrum(ctx) do
    if checkquest(ctx, 10_018) in [0, 1],
      do: donpcevent(ctx, "Prince#eisen4::OnEnable"),
      else: ctx
  end
end
