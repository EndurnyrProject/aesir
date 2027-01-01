defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Twonoble do
  @moduledoc """
  A hidden spot in the castle where two nobles can be overheard plotting against Prince Ernst.

  ## Behavior

  - Appraisers looking for the guest of the Walter family see both nobles appear, overhear
    their plan to poison Ernst, and advance the quest.
  - The nobles are hidden again before the scene ends. Nobody else notices anything.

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
        x: 163,
        y: 319,
        dir: 0,
        sprite: -1,
        name: "",
        scope: :pre_renewal,
        unique_name: "#twonoble",
        trigger: {3, 3}
      }
    ]

  @impl true
  def on_event("OnTouch", ctx), do: approach(ctx)

  @impl true
  def on_talk(ctx), do: approach(ctx)

  defp approach(ctx) do
    if get_char_var(ctx, :nkprince_eisen, 0) == 7, do: overhear_conspiracy(ctx), else: ctx
  end

  defp overhear_conspiracy(ctx) do
    ctx
    |> donpcevent("Young Noble#valter::OnEnable")
    |> donpcevent("Aged Noble#rihart::OnEnable")
    |> mes("[Aged Noble]")
    |> mes("You don't have to worry.")
    |> mes(
      "Once my Eigen Ahrum is chosen to be king, the Richard family will be a second magnate."
    )
    |> next()
    |> mes("[A man of Riehart Family]")
    |> mes(
      "Hehe, Ahrum is the most favorable and influential candidate already. You would be so amazing were you to fulfill this."
    )
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes(
      "Although Ahrum is a strong candidate, the prince of Gaebolg has a high reputation for his virtues too. For sure, it is better to confirm things."
    )
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes("So, are you on the project of Prince Ernst's poisoning?")
    |> next()
    |> mes("[A man of Riehart Family]")
    |> mes("Of course. Even an autopsy will not find it. ... You don't have to worry.")
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes("Ahrum will be elected, once the termination of prince Ernst happens, and then...")
    |> next()
    |> mes("[A man of Riehart Family]")
    |> mes("both family will lead this country, huhuhu.")
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes(
      "You must know what Walter and Gaebolg did. Both families stayed on top of the country."
    )
    |> next()
    |> mes("[A man of Riehart Family]")
    |> mes(
      "The weakest one of the seven families, Gaebolg Family, took power by uniting with Schmidt and Walter."
    )
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes(
      "Yes, that's why the union of Walter and Gaebolg is perfect. Moreover, Ahrum and Ernst... It's obviously the second coming of Schmidt and Heinrich."
    )
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes(
      "That's why the Walter family and the Gaebolg Family can't exist together. Their co-existence will bring destruction as it has done in the past."
    )
    |> next()
    |> mes("[A man of Riehart Family]")
    |> mes(
      "Thanks for that. It's good to go. All the people who know of the past will deny to be in league with Ahrum or Ernst."
    )
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes(
      "Anyway, we got a little bit more time. Keep the secret thoroughly; not to tell anyone."
    )
    |> next()
    |> mes("[A man of Riehart Family]")
    |> mes("Yes. For the glory of Rune-Midgarts.")
    |> next()
    |> mes("[A man of Walter Family]")
    |> mes("All the glory for Rune-Midgarts...")
    |> mes("Hmm?")
    |> next()
    |> emotion(:surprise)
    |> mes("[A man of Walter Family]")
    |> mes("Quiet... Someone comes.")
    |> mes("Ok... take care.")
    |> next()
    |> mes("[A man of Riehart Family]")
    |> mes("Never mind...")
    |> donpcevent("Young Noble#valter::OnDisable")
    |> donpcevent("Aged Noble#rihart::OnDisable")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("(Walter is the name of Ahrum.")
    |> mes("Richard is the name of Poe.)")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("(Is this the conspiracy of two families? What the hell..)")
    |> changequest(10_016, 10_017)
    |> set_char_var(:nkprince_eisen, 8)
    |> close()
  end
end
