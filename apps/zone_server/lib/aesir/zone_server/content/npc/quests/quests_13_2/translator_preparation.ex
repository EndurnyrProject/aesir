defmodule Aesir.ZoneServer.Content.Npc.Quests.Quests132.TranslatorPreparation do
  @moduledoc """
  Prepares the linked quests for the Episode 13.2 Translator quest.

  ## Behavior

  - Requires GM level 99 and a successful password check.
  - After confirmation, sets The Report to stage 14 or adds the Fairy and Giant quests.
    Both choices show the same reward message.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Gepard
    - Masao
    - Euphy
    - Joseph
    - Jeybla
    - Mazvi

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Restored both `F_GM_NPC` calls using the shared GM helper.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "mid_camp",
        x: 7,
        y: 3,
        dir: 0,
        sprite: 708,
        name: "Translator Preparation",
        scope: :shared,
        unique_name: "Translator Preparation#1"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc

  @title "[EP 13 Translator Quest Preparation]"
  @reward "Episode 13.1 - The Report Quest Reward Item Received."

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FGmNpc.call(ctx, [])

    {ctx, result} =
      ctx
      |> mes("[EP13 Translator Quest Preparation]")
      |> mes("First, you must confirm that you are my master.")
      |> next()
      |> FGmNpc.call([1854, 0])

    case result do
      -1 -> cancel(ctx)
      0 -> ctx |> mes(@title) |> mes("Try again.") |> close()
      _ -> choose_quest(ctx)
    end
  end

  defp choose_quest(ctx) do
    {ctx, choice} =
      ctx
      |> mes(@title)
      |> mes("I'm the NPC who gives the Episode 13.2 Translator Quest's Linked-Quest Items.")
      |> next()
      |> mes("What would you like to do?")
      |> next()
      |> select(["Receive EP13.1 Quest", "Receive Quest Window - Meeting with Fairy and Giant"])

    case choice do
      1 ->
        ctx
        |> mes(@title)
        |> mes(@reward)
        |> next()
        |> mes(@title)
        |> report_stage()
        |> confirm(:report)

      2 ->
        ctx
        |> mes(@title)
        |> mes("Episode 13.1 - Receiving the Quest window - Meeting with Fairy and Giant.")
        |> next()
        |> mes(@title)
        |> confirm(:fairy_and_giant)

      _ ->
        ctx
    end
  end

  defp report_stage(ctx) do
    mes(ctx, "Currently the Report Quest's Set Item is #{get_char_var(ctx, :ep13_1_edq, 0)}.")
  end

  defp confirm(ctx, quest) do
    {ctx, answer} = ctx |> mes("Do you want to proceed?") |> next() |> select(["No", "Yes"])

    if answer == 1 do
      cancel(ctx)
    else
      ctx |> mes(@title) |> mes(@reward) |> prepare(quest) |> close()
    end
  end

  defp prepare(ctx, :report), do: set_char_var(ctx, :ep13_1_edq, 14)
  defp prepare(ctx, :fairy_and_giant), do: ctx |> setquest(2158) |> setquest(2159)

  defp cancel(ctx), do: ctx |> mes(@title) |> mes("Cancelled") |> close()
end
