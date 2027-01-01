defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Eisen do
  @moduledoc """
  The door to Prince Ahrum's room.

  ## Behavior

  - Takes the player into Ahrum's room, or into the empty room after his death.
  - While the two princes make their pact, and again when it is called in, Ernst is shown
    inside.
  - Between the conspiracy and the last confrontation, one of four of Ahrum's monologues is
    overheard before entering.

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
        x: 318,
        y: 276,
        dir: 0,
        sprite: 45,
        name: "",
        scope: :pre_renewal,
        unique_name: "#eisen",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: open_door(ctx)

  @impl true
  def on_talk(ctx), do: open_door(ctx)

  defp open_door(ctx) do
    case get_char_var(ctx, :nkprince_eisen, 0) do
      stage when stage in [4, 5] ->
        ctx |> show_ernst() |> set_char_var(:nkprince_eisen, 5) |> enter_room()

      stage when stage in 9..12 ->
        ctx |> overhear_ahrum() |> enter_room()

      13 ->
        ctx |> show_ernst() |> enter_room()

      15 ->
        warp(ctx, "prt_castle", 318, 309)

      _ ->
        enter_room(ctx)
    end
  end

  defp show_ernst(ctx), do: donpcevent(ctx, "Prince#another_ern::OnEnable")

  defp enter_room(ctx), do: warp(ctx, "prt_castle", 318, 368)

  defp overhear_ahrum(ctx) do
    ctx
    |> monologue(Enum.random(1..4))
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("......")
    |> close2()
  end

  defp monologue(ctx, 1) do
    ctx
    |> hear_voice_inside()
    |> mes("[Ahrum]")
    |> mes(
      "I cannot have that qualification. I was raised in such a dirty place. I was so ignorant!"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("What's the capacity of a king? And what is clean politics...? Ahhhhhhhhhhh!!")
    |> next()
  end

  defp monologue(ctx, 2) do
    ctx
    |> hear_voice_inside()
    |> mes("[Ahrum]")
    |> mes("Proud family?... Famous...")
    |> mes("Birth?... King's family? ...What's all that about?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "To brother Ernst, from my family. It's sin. And I am a part of the sin. As a part of the family. Family's sin. Equal to my sin."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("I cannot... cover it anymore... Ern... I hope even you...")
    |> next()
  end

  defp monologue(ctx, 3) do
    ctx
    |> hear_voice_inside()
    |> mes("[Ahrum]")
    |> mes(
      "In the end, I am just being used... I make the most of my exertions and become the lead. That's all a part of the scenario..."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Damn it! Damn...!!")
    |> mes("I cannot accept it. Never. Never!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "My ancestor ^FF0000Schmidt^000000... What shall you do with this situation? No...were you just used like me... by others?"
    )
    |> next()
  end

  defp monologue(ctx, 4) do
    ctx
    |> mes("- I could hear Ahrum's voice ")
    |> mes("before getting into his room")
    |> mes("It was coming from inside.-")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "No, it's no good... No... In this phase, I will be the king. I shouldn't be the king... Ern... You should not forget the meaning of a real king."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "For the real king's appearance... I am going tonight.... to darkness for you. ...Ahhhhhhhh!!!"
    )
    |> next()
  end

  defp hear_voice_inside(ctx) do
    ctx
    |> mes("-You can hear Ahrum's voice")
    |> mes("before going into his room")
    |> mes("It's coming from inside.-")
    |> next()
  end
end
