defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceAnotherErn do
  @moduledoc """
  Prince Ernst visiting Ahrum's room, while the pact is made and when it is called in.

  ## Behavior

  - Hidden until an appraiser enters Ahrum's room for one of the two scenes.
  - In the first scene he and Ahrum agree to kill the other if one is corrupted.
  - In the second scene Ahrum forces him to keep that promise, and the dying scene's Ernst
    takes his place.
  - Talking to him at any other stage hides him.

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
        x: 314,
        y: 371,
        dir: 0,
        sprite: 985,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#another_ern"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#another_ern")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#another_ern")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#another_ern")

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :nkprince_eisen, 0) do
      5 -> make_pact(ctx)
      13 -> force_pact(ctx)
      _ -> disablenpc(ctx, "Prince#another_ern")
    end
  end

  defp make_pact(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("Whoever be the king,")
    |> mes("let's make Rune-Midgarts...")
    |> mes("the best country in the world, by helping each other.")
    |> next()
    |> mes("[Ernst]")
    |> mes("We can make it.")
    |> mes("No, we shall make it. For Brother and I together, we shall make it.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "But... If I am to reign, or help you; and if I am corrupted... you kill me... by your hand."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "In the opposite case, I will kill you too, you understand? So don't ever stray, and do not ever forget your determination."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother, you think about hell.")
    |> mes("It will never happen, so...")
    |> mes("Don't talk that way.")
    |> next()
    |> mes("[Ahrum]")
    |> mes("It is an assumption.")
    |> mes("Don't take it too seriously.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Alright, alright. Don't")
    |> mes("take it the wrong way.")
    |> mes("I have been acting for Brother and Kingdom, and I will be the same ever after.")
    |> next()
    |> emotion(:surprise)
    |> mes("[Ahrum]")
    |> mes("Ah, the appraiser has come.")
    |> mes("How could you appear so suddenly? Ern and I were in the middle of conversation.")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "What's wrong, brother? We were not talking about anything bad. We were just making our resolution firm."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("You came here in good timing.")
    |> mes("We've just decided to kill")
    |> mes("the other... if one of us is")
    |> mes("corrupt.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "By all means, be the witness of this agreement. You cannot say no. Because it is a very good thing, in some respects, for your work, isn't it?"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Br...Brother. You are way too suppressive. Our appraiser must have his own position and opinion."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "You still have a weak personality. I am not forcing something so difficult on him! Who cares? I take silence as a positive answer! My bid is successful! And our promise is formed too!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Haah...haha... Appraiser, I deeply apologize for offending you. Sorry, but there is no possibility of fulfilling this promise. So, just don't take this situation seriously... You know... When pigs fly... ~"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Now, let me return to my room. Keep up the good work, appraiser.")
    |> donpcevent("Prince#another_ern::OnDisable")
    |> set_char_var(:nkprince_eisen, 6)
    |> close()
  end

  defp force_pact(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes(
      "I told you that I don't want to be king, and I don't have any intention to change my mind!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother! I don't know why you are suffering so much! Are you this weak a creature?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Suffering? Me?..Aaahhh... It looks so...? Yeahh... Yes, it does. Stressful...Huhuhu...Hahaha!!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother, Ahrum...?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "...Is it only me that gets away... Anyhow, I am a disqualified person ... huhuhu. But, I've made a decision."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Ernst.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Yes?... Yes?")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Take this.")
    |> next()
    |> mes("- swish. - ")
    |> next()
    |> mes("- Ahrum casually throws a Bazerald to Ernst.-")
    |> next()
    |> mes("[Ernst]")
    |> mes("Eh?... What's this about?... A Bazerald of Walter family?...Why?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Now this is perfect timing. Even our witness is here! Ern, you remember our promise clearly, right?"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("What? Promise? Witness?...Ahh... Re-really...")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Yes, really. Now is the time.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Nonsense! Do you think I can do that to you?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Idiot! Being King should be followed by decisive action. I have no chances to be King. Corruption, and living like that, is worse than being killed by you..."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "B-but, you can live as you are! As if nothing happened. You are just needed to return to the way you were before. Brother, let me help you. Tell me everything you hide..."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "This is so moronic! Can you say that you are kingly?! Are you showing me sympathy now? You should be a man of sense! If not, you are not eligible as a king candidate!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Bu...but!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Talking back and forth is of no use! I cannot help it. If you keep insisting instead of trying to be a man of sense, then such a person should not be a king."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Ghh?! Brother?!")
    |> next()
    |> mes("(dagger thrusting sound)")
    |> specialeffect(:hit2)
    |> set_char_var(:nkprince_eisen, 14)
    |> donpcevent("Prince#another_ern::OnDisable")
    |> donpcevent("Prince#another_ern1::OnEnable")
    |> close()
  end
end
