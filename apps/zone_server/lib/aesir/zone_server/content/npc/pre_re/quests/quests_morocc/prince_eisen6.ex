defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceEisen6 do
  @moduledoc """
  Prince Ahrum's desperate quarrel with Prince Ernst in Ernst's room.

  ## Behavior

  - Hidden until an appraiser who witnessed the other five quarrels enters the room.
  - Witnessing the quarrel advances the quest to the last confrontation and hides him again.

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
        x: 368,
        y: 310,
        dir: 1,
        sprite: 983,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#eisen6"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#eisen6")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#eisen6")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#eisen6")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Bro, tell me again. You just said something?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Ok. Let me tell you. This Rune-Midgarts is rubbish. You and I struggle in the dump of trash, and we are all same with it, even if it cannot be recycled."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother, what's wrong? Are you insane?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Insane? I am fully sane....J.m...I am just fed up with this disgusting reality, my lovely brother."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Reality? What reality? What did you perceive? You are not like as you are. I totally can't help you!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "I am as I usually am, Ernst. Just, reality is dirty, and I realized that I am trapped in the crap. I can't get out of here."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Liar! You always told me that you have possibilities in your book! You always behaved proudly!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Shut up.")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "It's dirty and not good. That's why we should correct it. We already know about this situation, but why do you act like this!!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("...I told you, don't make noise!")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "No. Corruption is mutually agreed, and you brought me here, and because of your presence, I can depend on you!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Shut up Shut up!!!!!!!!!!!!")
    |> next()
    |> mes("[Ernst]")
    |> mes("......!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Meaningless actions cannot be welcomed! Being manipulated by dirt is disgusting. I was ignorant, I felt that I acted by my will, but now I realize I was manipulated!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "King?! What's that for?! That's nothing! Even if we make a new world, nothing is changed!! We are like in a play. A picture is someone's intention... only drawn!! Right?!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "What are you talking about? I totally can't understand! Are you saying you are not in the status quo? Yes? What the heck are you talking about!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Shut up! Without knowing anything, you don't know when you can be killed. You don't get me yet.... ah...! You need to not know this!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Br...Brother, will you keep insisting on this? Our relationship is this short?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Shut up! If you are not contented, you can kill me as we promised! You... me... me...!! I don't wanna talk about it any more, I am going back to my room!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Ah. Hold on a moment Brother! Ahrum!")
    |> next()
    |> mes("[Ahrum]")
    |> mes("I... don't know! King... you!")
    |> next()
    |> mes("-Ahrum blushes")
    |> mes("and leaves the room. He seems to be utterly fatigued.-")
    |> next()
    |> mes("[Ernst]")
    |> mes("Ahrum... Ahrum...")
    |> changequest(10_023, 10_024)
    |> set_char_var(:nkprince_eisen, 13)
    |> donpcevent("Prince#eisen6::OnDisable")
    |> close()
  end
end
