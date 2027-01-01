defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceEisen5 do
  @moduledoc """
  Prince Ahrum quarrelling with Prince Peter in the latter's room.

  ## Behavior

  - Hidden until an appraiser investigating Ahrum's behavior enters the room.
  - Witnessing the quarrel completes its quest and hides him again.
  - Once all five quarrels are witnessed, the confrontation between Ahrum and Ernst starts.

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
        x: 364,
        y: 372,
        dir: 1,
        sprite: 983,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#eisen5"
      }
    ]

  @quarrels 10_018..10_022

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#eisen5")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#eisen5")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#eisen5")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("Peter, what will you do if your work doesn't mean anything?")
    |> next()
    |> mes("[Peter]")
    |> mes(
      "...I don't know what you are talking about, but meaningless things do not exist. I don't think you know about that."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Buzzzz. You are wrong. There is a thing that is meaningless itself. Clearly speaking, the action becomes meaningless without knowing its meaning..."
    )
    |> next()
    |> mes("[Peter]")
    |> mes(
      "Are you trying to explain... clearly? It's getting more complicated. What exactly do you want to say? Let me get it directly."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "...Whatever I do or do not do, I am just being manipulated by some thing. To make it worse, I hurt others as I am in that some thing only."
    )
    |> next()
    |> mes("[Peter]")
    |> mes("......")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "The worst thing is, I feel I just become timid with knowing and understanding the some thing itself.."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "But it is the same with you. If you really want to express gratitude towards the girl, you should have visited her in person. You couldn't do it, could you?"
    )
    |> next()
    |> mes("[Peter]")
    |> mes(
      "...Ahrum, what's wrong with you? You are not the Ahrum I know. What's made you like this?"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Hmph..The some thing. Nothing. It's meaningless. Reality, that's all. It was nice talking to you. Bye-bye, and live like what you used to live like, ever after."
    )
    |> next()
    |> mes("[Peter]")
    |> mes("......Eigen Ahrum. You...")
    |> next()
    |> mes("-Ahrum shows a gloomy facial expression and leaves the room.-")
    |> next()
    |> mes("[Peter]")
    |> mes("......")
    |> completequest(10_019)
    |> finish_quarrels()
    |> donpcevent("Prince#eisen5::OnDisable")
    |> close()
  end

  defp finish_quarrels(ctx) do
    if Enum.all?(@quarrels, &(checkquest(ctx, &1) == 2)) do
      ctx |> setquest(10_023) |> set_char_var(:nkprince_eisen, 11)
    else
      ctx
    end
  end
end
