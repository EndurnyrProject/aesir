defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.Seals.BrisingamenSeal.PersonnelRecord do
  @moduledoc """
  Reveals Lowen Ellenen's classified record during the Brisingamen seal quest.

  ## Behavior

  - The librarian blocks attempts outside the seal window or the two reading stages.
  - Each attempt has a one-in-three chance of revealing the full record. Interrupted
    readers resume at the secret mark on their next attempt.
  - The librarian sends the reader away whether or not they finish.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Capuche (changelog)

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "prt_castle",
        x: 80,
        y: 52,
        dir: 0,
        sprite: 111,
        name: "Personnel Record",
        scope: :pre_renewal,
        unique_name: "Personnel Record#book1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    if get_server_var(ctx, "God2", 0) < get_server_temp_var(ctx, "god_check1", 0) or
         get_server_var(ctx, "God3", 0) >= get_server_temp_var(ctx, "god_check2", 0) do
      warn_reader(ctx, "What are you doing?")
    else
      case get_char_var(ctx, :god_brising, 0) do
        25 -> first_reading(ctx)
        26 -> resume_reading(ctx)
        _ -> warn_reader(ctx, "What are you doing here?")
      end
    end
  end

  defp warn_reader(ctx, question) do
    ctx |> mes("[Librarian]") |> mes(question) |> mes("Don't touch anything!") |> close()
  end

  defp first_reading(ctx) do
    ctx =
      ctx
      |> mes(
        "^3355FFYou took the book from the shelf while the librarian was dozing. According to the Crusader Personnel Records, there's only one recruit that was named Lowen Ellenen."
      )
      |> next()
      |> reader()
      |> mes("Lowen Ellenen...")
      |> mes("Member of the")
      |> mes("2nd squad...")
      |> mes("Age 22...")
      |> mes("Female...")
      |> next()
      |> reader()
      |> mes("Became a fugitive?")
      |> mes("This isn't the same")
      |> mes("information the")
      |> mes("Librarian told me!")
      |> next()

    if Enum.random(1..3) == 1 do
      ctx |> secret_mark() |> finish_reading()
    else
      ctx
      |> librarian_wakes()
      |> set_char_var(:god_brising, 26)
      |> next()
      |> reader()
      |> mes("(Nuts...!")
      |> mes("I didn't get")
      |> mes("to finish reading!)")
      |> leave()
    end
  end

  defp resume_reading(ctx) do
    ctx = secret_mark(ctx)

    if Enum.random(1..3) == 1 do
      finish_reading(ctx)
    else
      ctx |> librarian_wakes() |> leave()
    end
  end

  defp secret_mark(ctx) do
    ctx
    |> reader()
    |> mes("I should read this")
    |> mes("from the point where")
    |> mes("I left off...")
    |> next()
    |> reader()
    |> mes("Huh...?")
    |> mes("What's this mark")
    |> mes("here at the bottom?")
    |> mes("Some kind of secret?")
    |> next()
    |> reader()
    |> mes("No wonder the librarian")
    |> mes("seemed to hesitate before")
    |> mes("saying anything. Huh.")
    |> mes("Now let's see...")
    |> next()
  end

  defp finish_reading(ctx) do
    ctx
    |> mes("[Personnel Record]")
    |> mes(
      "^663300Lowen, of the 2nd squad, returned to her detachment 3 days after the incident. A trial was held, and she was judged guilty of fleeing when ordered to fight.^000000"
    )
    |> next()
    |> mes("[Personnel Record]")
    |> mes(
      "^663300Despite the severity of this offense, she was only discharged from the Crusaders and the holy power granted to her was forcibly removed...^000000"
    )
    |> next()
    |> reader()
    |> mes("She was forced to leave the Crusaders?! That's ridiculous!")
    |> next()
    |> reader()
    |> mes(
      "Did they want to sentence her to death or what? That's almost too cruel. She must have been humiliated..."
    )
    |> next()
    |> mes("[Personnel Record]")
    |> mes(
      "^6633002 years later after the incident, an expedition team found rusty armor shards, a broken sword"
    )
    |> mes("and some effects belonging to")
    |> mes("Lowen Ellenen.^000000")
    |> next()
    |> mes("[Personnel Record]")
    |> mes("^663300However, this information")
    |> mes("is highly classified. Officially, Lowen Ellenen died during the mission.^000000")
    |> next()
    |> reader()
    |> mes("They thought she brought")
    |> mes("disgrace to the Crusaders?")
    |> mes("This sounds pretty messy.")
    |> mes("Should I try to meet her again?")
    |> next()
    |> librarian_wakes()
    |> set_char_var(:god_brising, 30)
    |> leave()
  end

  defp reader(ctx), do: mes(ctx, "[#{char_name(ctx, 0)}]")

  defp librarian_wakes(ctx) do
    ctx
    |> mes("[Librarian]")
    |> mes("^666666*Yawn...*^000000")
    |> mes("What the...?")
    |> mes("who are you!")
    |> mes("Get the hell")
    |> mes("out of here!")
  end

  defp leave(ctx), do: ctx |> close2() |> warp("prt_castle", 94, 37)
end
