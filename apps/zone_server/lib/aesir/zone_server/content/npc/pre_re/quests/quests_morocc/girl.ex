defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Girl do
  @moduledoc """
  A girl in Al De Baran once wrote a kind letter to Prince Peter.

  ## Behavior

  - Takes a Bunch of Flowers on Peter's behalf while his errand is open, then sends the
    adventurer back to him.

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
        map: "aldebaran",
        x: 132,
        y: 184,
        dir: 3,
        sprite: 96,
        name: "Girl",
        scope: :pre_renewal,
        unique_name: "Girl#prince"
      }
    ]

  @impl true
  def on_talk(ctx) do
    if checkquest(ctx, 10013) in [0, 1] and count_item(ctx, 744) > 0 do
      accept_flowers(ctx)
    else
      ctx
      |> mes("[Girl]")
      |> mes("Hey you, have you heard the story of Daddy-Long-Legs? ... ...")
      |> close()
    end
  end

  defp accept_flowers(ctx) do
    ctx
    |> mes("[Girl]")
    |> mes("Wooah, Uncle Peter sent these flowers")
    |> mes("for me?")
    |> mes("Hmmm~ They smell really good.")
    |> next()
    |> mes("[Girl]")
    |> mes("Hehe~ You must be a friend of Peter's.")
    |> mes("When you have a chance to meet him")
    |> mes("later, please give my regards to uncle Peter.")
    |> mes("Tell him that I loved the flowers so so much...")
    |> mes("Okay, see you later.")
    |> next()
    |> mes("[Girl]")
    |> mes("I will go home early and")
    |> mes("Put these flowers in a vase.")
    |> mes("Lalala~")
    |> delitem(744, 1)
    |> changequest(10013, 10014)
    |> close()
  end
end
