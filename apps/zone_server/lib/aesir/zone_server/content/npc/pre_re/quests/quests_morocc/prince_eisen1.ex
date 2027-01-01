defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceEisen1 do
  @moduledoc """
  Prince Ahrum quarrelling with Prince Erich in the latter's room.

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
        x: 272,
        y: 372,
        dir: 1,
        sprite: 983,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#eisen1"
      }
    ]

  @quarrels 10_018..10_022

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#eisen1")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#eisen1")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#eisen1")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes(
      "Moron. You'll never be a king. All throughout your life... Don't you know it? Such a junk addict!!"
    )
    |> next()
    |> mes("[Erich]")
    |> mes(
      "...I am not trying to be, but swear words don't make me feel very good. What's wrong with you all of a sudden?"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "I am just fed up with you. Even a jerk like you is a candidate for king? I feel sick and nauseated about this king succession."
    )
    |> next()
    |> mes("[Erich]")
    |> mes(
      "Yeah, it's not that wrong. But I am the representative of the Nerious family. I cannot stand for your insults."
    )
    |> next()
    |> mes("[Erich]")
    |> mes(
      "Is your family aware of your crazy actions? You are ruining your name, and of your family."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("...! Yes... I give a crap. No... My existence too! Kukuku...hahahahaha!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Yes, you and I are both disqualified! Hahahaha!! The freaking addict reveals the truth! Yes, hahahahahaha!!"
    )
    |> next()
    |> mes("[Erich]")
    |> mes("... Crazy jerk. Beat it. I don't want to talk with you anymore.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Yes, I am going now. Family shame?!! Hahahaha... What is a family!! Kkkkkk!! Very interesting!"
    )
    |> next()
    |> mes("-Ahrum, seems to be out of his mind, as he approaches the door-")
    |> next()
    |> mes("[Erich]")
    |> mes("...Nuts.")
    |> completequest(10_020)
    |> finish_quarrels()
    |> donpcevent("Prince#eisen1::OnDisable")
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
