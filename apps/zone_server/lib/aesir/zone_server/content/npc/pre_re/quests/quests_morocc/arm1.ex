defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Arm1 do
  @moduledoc """
  A spot in Ahrum's empty room where the player remembers his last words.

  ## Behavior

  - Plays on every visit once Ahrum is dead. It changes nothing.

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
        x: 316,
        y: 313,
        dir: 0,
        sprite: 111,
        name: "",
        scope: :pre_renewal,
        unique_name: "#arm1",
        trigger: {3, 3}
      }
    ]

  @impl true
  def on_event("OnTouch", ctx), do: approach(ctx)

  @impl true
  def on_talk(ctx), do: approach(ctx)

  defp approach(ctx) do
    if get_char_var(ctx, :nkprince_eisen, 0) > 14, do: remember_ahrum(ctx), else: ctx
  end

  defp remember_ahrum(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("..............")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("What thoughts did he have, and how did he decide to become King in this room?")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("What situation...")
    |> mes("pulled him back to an irreparable place?")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("I can't ask him anymore, and there are no clues left. Just what's left is...")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "~~If you react wrongfully to this incident, my death will be worthless...kuk... Do you understand?~~"
    )
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("..............")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("...Keeping silent for him.")
    |> mes("Taking the burden that he left... all throughout my life.")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("...Rest in peace.")
    |> close()
  end
end
