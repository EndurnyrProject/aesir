defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceAnotherErn1 do
  @moduledoc """
  Prince Ernst beside the dying Ahrum.

  ## Behavior

  - Hidden until Ahrum forces him to keep their pact.
  - Ahrum asks the appraiser to stay silent about the truth. Either answer leads to his death,
    which ends the princes' appraisal and moves the player out of the room.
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
        y: 372,
        dir: 0,
        sprite: 985,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#another_ern1"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Prince#another_ern1")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Prince#another_ern1")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Prince#another_ern1")

  @impl true
  def on_talk(ctx) do
    if get_char_var(ctx, :nkprince_eisen, 0) == 14,
      do: hear_last_wish(ctx),
      else: disablenpc(ctx, "Prince#another_ern1")
  end

  defp hear_last_wish(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Ernst]")
      |> mes(
        "Bbb... Brother?... You... told me you would kill me... You just wanted to be killed by me??... Bbb...brother?..."
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Huhu... Not at all. I just wanted to kill you... That's it... Good job, Ern... This is legal, self-defense; killing a villain... right?"
      )
      |> next()
      |> mes("[Ernst]")
      |> mes(
        "B..Brother... even now it is not too late! If you go to a medic, you can be restored!"
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "It's too late... Once your vital organs are stabbed... I wonder how could I stay alive... or even how I could come back to life... I don't need to live."
      )
      |> next()
      |> mes("[Ernst]")
      |> mes("B..Brother....How...how could you?!")
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Goodbye, my brother... Be King, and change this nation. You... You can make it...guk..."
      )
      |> next()
      |> mes("[Ernst]")
      |> mes(
        "...Brother...Brother... Why... Why... How can your face look so satisfied? How...? Brother..."
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Huhu...You don't need to know that. By the way, you kept your promise... You should be king... But if you are lost, and stray, I will come kill you at any time... from hell!!"
      )
      |> next()
      |> mes("[Ernst]")
      |> mes("I...I don't know! I don't know what's going on!")
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "You don't need to... What you have to know about is that there was a sacrifice from me. To make my death meaningful, you should be a good king. That's my conviction... That's it..guk..! Don't lose my words... gukkuk."
      )
      |> next()
      |> mes("[Ernst]")
      |> mes("Idiot... Moron...")
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Ahh... Appraiser, do you know what you have to do? Be mindful of your words. About what you saw, what you heard... You must not tell all of your experience to the inspector."
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Ern killed a villain here who bullied around.. I had no chance... He showed decisive action, and that will deserve him the right to be king..."
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "If you react wrongfully to this incident, my death will be worthless...kuk... Do you understand?"
      )
      |> next()
      |> select(["... Okay I will follow your will...", "......"])

    case choice do
      1 -> ctx |> promise_silence() |> witness_death()
      2 -> ctx |> say_nothing() |> witness_death()
      _ -> ctx
    end
  end

  defp promise_silence(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("... Okay, I will follow your will. Don't worry...")
    |> next()
  end

  defp say_nothing(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("......")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Ignorance... is positive... It means... My bid... is successful...")
    |> next()
  end

  defp witness_death(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("Now... I can die... with peace... Thank... you very... much, both... of you.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother...")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Then, perpetually... Bye... Sorry ... now I can't go fishing.")
    |> next()
    |> mes("[Ernst]")
    |> mes("B...bro?")
    |> next()
    |> mes("[Ahrum]")
    |> mes("......")
    |> next()
    |> mes("[Ernst]")
    |> mes("B... bro, brother!")
    |> next()
    |> mes("[Ahrum]")
    |> mes("......")
    |> next()
    |> mes("[Ernst]")
    |> mes("Brotherrrrrrrr!!!")
    |> next()
    |> set_char_var(:nkprince_eisen, 15)
    |> set_char_var(:nk_prince, 7)
    |> donpcevent("Prince#another_ern1::OnDisable")
    |> changequest(10_024, 10_025)
    |> close2()
    |> warp("prt_castle", 318, 273)
  end
end
