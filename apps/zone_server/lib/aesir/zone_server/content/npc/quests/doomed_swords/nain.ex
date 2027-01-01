defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwords.Nain do
  @moduledoc """
  Nain shares the history of the accursed Executioner.

  ## Behavior

  - Records the Executioner rumor needed to commission that sword.
  - Lets a player who already met Ghatu's introduction approach the blacksmith.
  - Gives the short reply only while this is the sole rumor or order recorded; otherwise the full
    tale repeats.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Lupus

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "izlude_in",
        x: 173,
        y: 88,
        dir: 2,
        sprite: 102,
        name: "Nain",
        scope: :shared,
        unique_name: "Nain#magum"
      }
    ]

  @rumor 4

  @impl true
  def on_talk(ctx) do
    if get_char_var(ctx, :dmdswrd_Q2, 0) == @rumor do
      ctx
      |> mes("[Nain]")
      |> mes("It doesn't matter how")
      |> mes("powerful the Executioner")
      |> mes("is: if it were to end up in")
      |> mes("my hands, I would get rid")
      |> mes("of it right away. I'd never risk losing my mind to that curse...")
      |> close()
    else
      ctx
      |> mes("[Nain]")
      |> mes("Long ago, one sword")
      |> mes("was used to behead all")
      |> mes("the criminals that had been")
      |> mes("sentenced to death. That")
      |> mes("accursed blade is known")
      |> mes("as the Executioner.")
      |> next()
      |> mes("[Nain]")
      |> mes("As the Executioner slayed")
      |> mes("more criminals, the rage and")
      |> mes("bloodlust of its victims began")
      |> mes("to accumulate upon the blade.")
      |> mes("Although the sword gained great strength, it was tainted by evil.")
      |> next()
      |> mes("[Nain]")
      |> mes("The last person to wield")
      |> mes("the Executioner almost lost")
      |> mes("his mind to the sword. He saved himself by giving it to a talented")
      |> mes("blacksmith who would destroy it for him, thus saving his soul.")
      |> next()
      |> mes("[Nain]")
      |> mes("This mysterious blacksmith")
      |> mes("was never seen again in the")
      |> mes("city of Prontera, but rumor has")
      |> mes("it that if you can find him, he")
      |> mes("can forge that accursed")
      |> mes("Executioner anew...")
      |> learn_about_blacksmith()
      |> record_rumor()
      |> close()
    end
  end

  defp learn_about_blacksmith(ctx) do
    if get_char_var(ctx, :event_magum, 0) == 1,
      do: set_char_var(ctx, :event_magum, 5),
      else: ctx
  end

  defp record_rumor(ctx) do
    rumors = get_char_var(ctx, :dmdswrd_Q2, 0)
    set_char_var(ctx, :dmdswrd_Q2, :erlang.bor(rumors, @rumor))
  end
end
