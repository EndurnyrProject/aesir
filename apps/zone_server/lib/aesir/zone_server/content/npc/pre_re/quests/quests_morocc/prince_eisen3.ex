defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceEisen3 do
  @moduledoc """
  Prince Ahrum quarrelling with Prince Helmut in the latter's room.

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
        x: 286,
        y: 201,
        dir: 7,
        sprite: 983,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#eisen3"
      }
    ]

  @quarrels 10_018..10_022

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#eisen3")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#eisen3")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#eisen3")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes(
      "Military maniac! Jerk! Do you think power can solve everything? In all situations, do you think people can live peacefully?!"
    )
    |> next()
    |> mes("[Helmut]")
    |> mes("You are fully violent now.")
    |> mes("By your theory, you are also not eligible for the king's quality!")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Yes, you talk well. Bah!")
    |> mes("I don't have quality!!")
    |> mes("But you are worse than me! King candidate?? You are just a war monger!")
    |> next()
    |> mes("[Helmut]")
    |> mes("You have come here to offend me? Do you think you can beat me, Eigen Ahrum?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Fight? That's so rubbish. I don't care for it. I just came here to shoot what I want to say to you. I don't even feel like fighting with you. I am leaving!"
    )
    |> next()
    |> mes("[Helmut]")
    |> mes("Hold on, coward! Are you fleeing now?! Such a coward! Let's finish our battle!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Coward.. that's a very nice word. Yes, I am. I am leaving. Ta-tah! You are worse than a bad coward...like me! Bye-bye war monger!"
    )
    |> next()
    |> mes("-Ahrum grins with a vague feeling towards an irritated Helmut, and leaves the room.-")
    |> next()
    |> mes("[Helmut]")
    |> mes("That is... such a villain!!!")
    |> completequest(10_022)
    |> finish_quarrels()
    |> donpcevent("Prince#eisen3::OnDisable")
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
