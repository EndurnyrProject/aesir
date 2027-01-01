defmodule Aesir.ZoneServer.Content.Npc.Quests.GunslingerQuests.Ravey do
  @moduledoc """
  Ravey, the man in the Lighthalzen slums who ambushes Garrison's courier.

  ## Behavior

  - Attacks a player who delivers Garrison's spare parts (`gun_gs` 2), leaving them with a
    tenth of their HP, and moves the quest on to the report (`gun_gs` 3).
  - Sends a player who was already attacked back to Garrison.
  - Only mumbles to everyone else.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Playtester
    - Lazarus^
    - SinSloth
    - Lupus
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script quests/gunslinger_quests.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "lighthalzen", x: 322, y: 247, dir: 6, sprite: 86, name: "Ravey", scope: :shared}
    ]

  @impl true
  def on_talk(ctx), do: quest_progress(ctx, get_char_var(ctx, :gun_gs, 0))

  defp quest_progress(ctx, 2) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Excuse me. Hello.")
    |> mes("I'm here to give you replacement parts for defective Gunslin...")
    |> next()
    |> mes("[Ravey]")
    |> mes("You!!!")
    |> mes("Huuut~!!")
    |> mes("Die!!!")
    |> set_char_var(:gun_gs, 3)
    |> percent_heal(hp: 100, sp: 0)
    |> percent_heal(hp: -90, sp: 0)
    |> next()
    |> describe_attack()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("You run away without looking back.")
    |> mes("Let's hurry back to Garrison.-")
    |> close()
  end

  defp quest_progress(ctx, 3) do
    ctx
    |> describe_attack()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Let's hurry back to Garrison.-")
    |> close()
  end

  defp quest_progress(ctx, _stage) do
    ctx
    |> mes("[Ravey]")
    |> mes("Ugh...")
    |> mes("Err.. Err..")
    |> mes("......")
    |> close()
  end

  defp describe_attack(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes(
      "- The man called Ravey suddenly attacks, as if he was waiting for the word Gunslinger...-"
    )
    |> mes("You nearly died.-")
    |> next()
  end
end
