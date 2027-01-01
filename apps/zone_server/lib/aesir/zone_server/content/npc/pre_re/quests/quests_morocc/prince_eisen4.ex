defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceEisen4 do
  @moduledoc """
  Prince Ahrum quarrelling with Prince Poe in the latter's room.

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
        x: 388,
        y: 205,
        dir: 6,
        sprite: 983,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#eisen4"
      }
    ]

  @quarrels 10_018..10_022

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#eisen4")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#eisen4")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#eisen4")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes(
      "You always care about gambling. But, why don't you care about your surrondings first, eh? Young master of Richard?"
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "Why are you teasing me, now? At least I feel I have dice with higher numbers than you... You don't think so?"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Posh! You keep talking about dice. Listen. You can feel that I roll lower numbers of dice than you... But you have already failed before the roll of your dice! Do you know that?!"
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "What are you talking about? I can't get you. I've lost to whom? I don't know why you are talking like that."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "You can't know it! So what?! If you know, what can you do? You have too much pride over everything. Do you think you can foster a deeply rotten tree, to become a healthy tree?!"
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "If you want to say something, you have to say it clearly. Are you announcing a loss and defeat? Is my luck so dreadful, Eigen Ahrum?"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Yes, I announce my defeat. But it is not to you. You are a loser like me. Before getting into important business, you are ruined by an environmental element."
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "...What the hell are you talking about? Environment? I totally don't get you. It is never clear."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "You'd better not understand it. If you know this, you will lose your health. Don't care for it... for the rest of your life!!"
    )
    |> next()
    |> mes("[Poe]")
    |> mes("Ho- hold! Look, Ahrum!")
    |> mes("Hold on! Eigen Ahrum! Hey!")
    |> next()
    |> mes("-Ahrum totally neglects the")
    |> mes("voice calling him and leaves the room, with a lonely countenance.-")
    |> next()
    |> mes("[Poe]")
    |> mes("What... What. It's not fun.")
    |> mes("I totally couldn't get him.")
    |> completequest(10_018)
    |> finish_quarrels()
    |> donpcevent("Prince#eisen4::OnDisable")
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
