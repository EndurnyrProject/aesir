defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Helmut do
  @moduledoc """
  The door to Prince Helmut's room.

  ## Behavior

  - Takes the player into the room.
  - Ahrum is shown inside while the player still has to witness his quarrel with Helmut.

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
        x: 330,
        y: 271,
        dir: 0,
        sprite: 45,
        name: "",
        scope: :pre_renewal,
        unique_name: "#helmut",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: open_door(ctx)

  @impl true
  def on_talk(ctx), do: open_door(ctx)

  defp open_door(ctx), do: ctx |> show_ahrum() |> warp("prt_castle", 290, 208)

  defp show_ahrum(ctx) do
    if checkquest(ctx, 10_022) in [0, 1],
      do: donpcevent(ctx, "Prince#eisen3::OnEnable"),
      else: ctx
  end
end
