defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Arm do
  @moduledoc """
  A spot in the castle where the player reflects on Ahrum's death after the final report.

  ## Behavior

  - Plays once, when the player comes by after the final report.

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
        x: 121,
        y: 168,
        dir: 0,
        sprite: 111,
        name: "",
        scope: :pre_renewal,
        unique_name: "#arm",
        trigger: {4, 4}
      }
    ]

  @impl true
  def on_event("OnTouch", ctx), do: approach(ctx)

  @impl true
  def on_talk(ctx), do: approach(ctx)

  defp approach(ctx) do
    if get_char_var(ctx, :nk_prince, 0) == 8, do: reflect_on_succession(ctx), else: ctx
  end

  defp reflect_on_succession(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("..............")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Milk is all spilt.")
    |> mes("Just forget about it.")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Who is going to have the throne instead of him?")
    |> next()
    |> set_char_var(:nk_prince, 9)
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Oh no...")
    |> close()
  end
end
