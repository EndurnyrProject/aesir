defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Guard do
  @moduledoc """
  A castle guard who keeps the hidden door to the princes' gathering place.

  ## Behavior

  - Lets appraisers of the princes through the hidden door.
  - Pretends to be resting when anyone else asks.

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
        x: 176,
        y: 170,
        dir: 5,
        sprite: 105,
        name: "Guard",
        scope: :pre_renewal,
        unique_name: "Guard#princein"
      }
    ]

  @impl true
  def on_talk(ctx) do
    if get_char_var(ctx, :nk_prince, 0) > 4, do: open_hidden_door(ctx), else: play_dumb(ctx)
  end

  defp open_hidden_door(ctx) do
    ctx
    |> mes("[Guard of a strange place]")
    |> mes(
      "You can go to the room where princes gather, through the hidden door. For security reasons, it is totally guarded and hidden."
    )
    |> next()
    |> mes("[Guard of a strange place]")
    |> mes("Let me open the door.")
    |> close2()
    |> warp("prt_castle", 220, 312)
  end

  defp play_dumb(ctx) do
    ctx
    |> mes("[Guard of a strange place]")
    |> mes("I just came here to rest. For location information, you can ask it of others.")
    |> close()
  end
end
