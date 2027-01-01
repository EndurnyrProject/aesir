defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceEisen2 do
  @moduledoc """
  Prince Ahrum quarrelling with Prince Urugen in the latter's room.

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
        x: 336,
        y: 202,
        dir: 7,
        sprite: 983,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#eisen2"
      }
    ]

  @quarrels 10_018..10_022

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#eisen2")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#eisen2")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#eisen2")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Urugen]")
    |> mes("What did you say? Ahrum?")
    |> mes("Hey! What did you just say to me? Ahrum?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "I can say it a zillion times! Urugen, you are not beautiful at all! Not even a bit! In fact, your look is very ugly and obscene!"
    )
    |> next()
    |> mes("[Urugen]")
    |> mes("That's very rude! How could a dirty germ like you talk like that to me!")
    |> mes("you like germ can talk like that")
    |> mes("to me!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Dirty? Yes, I am. I am dirty. But it is not a problem of mine. Everything is dirty! I cannot stand it anymore!"
    )
    |> next()
    |> mes("[Urugen]")
    |> mes(
      "Hm! I can agree with your words, the world is obscene, but you cannot bring me down to that level! I cannot forgive your words! Never, ever!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "What if you can't forgive me? What shall you do? That's good. Are you gonna kill me? Will you kill me? Kill me? Haha? You are being called beautiful only when calling yourself!"
    )
    |> next()
    |> mes("[Urugen]")
    |> mes(
      "Akk! I cannot stand this! Such low behavior and words ...? You are no prince. I don't want to face you anymore! Get out of here!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "You don't have enough quality. You don't have belief to eliminate evil. By will, you are rubbish. I don't want to be with rubbish either! Stay in your world forever and never come out of it!"
    )
    |> next()
    |> mes("-Ahrum strides out of the room, grumbling...-")
    |> next()
    |> mes("[Urugen]")
    |> mes(
      "...You are so low. I misjudged you. You are not of the few that have an artistic view. I totally saw you the wrong way."
    )
    |> completequest(10_021)
    |> finish_quarrels()
    |> donpcevent("Prince#eisen2::OnDisable")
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
