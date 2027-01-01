defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Babayagain do
  @moduledoc """
  Entrance to Baba Yaga's hut, guarded during the endless winter quest.

  ## Behavior

  - Warps players into the hut unless the soldiers are looking for them.
  - At quest step 11, the soldiers arrest the player, advance the quest to step 12 and take
    them to the Csar.
  - At steps 12 and 13, the soldiers question the player, who can run away or stay outside.
  - The soldiers are shown to everyone nearby and hidden again when the dialogue ends.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Kisuka
    - $ephiroth
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "mosk_dun02",
        x: 53,
        y: 220,
        dir: 4,
        sprite: 45,
        name: "",
        scope: :shared,
        unique_name: "#babayagain",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch", ctx) do
    case get_char_var(ctx, :mos_nowinter, 0) do
      11 -> arrest(ctx)
      step when step in [12, 13] -> question_return(ctx)
      _ -> warp(ctx, "mosk_in", 215, 41)
    end
  end

  @impl true
  def on_talk(ctx), do: ctx

  defp arrest(ctx) do
    ctx
    |> show_soldiers()
    |> mes("[Soldier]")
    |> mes("Halt right there!")
    |> next()
    |> mes("[Soldier]")
    |> mes("We have information")
    |> mes("that you've been secretly")
    |> mes("communicating with")
    |> mes("Baba Yaga, the Horrible.")
    |> next()
    |> mes("[Soldier]")
    |> mes("If you have something to say,")
    |> mes("speak to the Csar.")
    |> mes("Come with us.")
    |> close2()
    |> hide_soldiers()
    |> set_char_var(:mos_nowinter, 12)
    |> warp("mosk_in", 125, 92)
  end

  defp question_return(ctx) do
    {ctx, choice} =
      ctx
      |> show_soldiers()
      |> mes("[Soldier]")
      |> mes("We expected")
      |> mes("that you would appear again.")
      |> mes("What is your business with the Csar?")
      |> next()
      |> select(["Run away.", "Explain the situation."])

    ctx = if choice == 1, do: run_away(ctx), else: explain_situation(ctx)

    hide_soldiers(ctx)
  end

  defp run_away(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("I should get out of here...")
    |> close2()
    |> warp("mosk_dun02", 100, 100)
  end

  defp explain_situation(ctx) do
    ctx
    |> mes("-I explain what happend until now.-")
    |> next()
    |> mes("[Soldier]")
    |> mes("If you have something to say, speak")
    |> mes("to the Csar.")
    |> mes("If you leave to this place,")
    |> mes("you will be considered as our enemy.")
    |> close2()
  end

  defp show_soldiers(ctx) do
    ctx
    |> donpcevent("Soldier1#mos::OnEnable")
    |> donpcevent("Soldier2#mos::OnEnable")
    |> donpcevent("Soldier3#mos::OnEnable")
  end

  defp hide_soldiers(ctx) do
    ctx
    |> donpcevent("Soldier1#mos::OnInit")
    |> donpcevent("Soldier2#mos::OnInit")
    |> donpcevent("Soldier3#mos::OnInit")
  end
end
