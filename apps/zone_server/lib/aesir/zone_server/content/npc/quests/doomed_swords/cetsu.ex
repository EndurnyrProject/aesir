defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwords.Cetsu do
  @moduledoc """
  Cetsu shares the story of the Grimtooth dagger.

  ## Behavior

  - Records the Grimtooth rumor needed to commission that dagger.
  - Lets a player who already met Ghatu's introduction approach the blacksmith.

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
        map: "morocc",
        x: 281,
        y: 178,
        dir: 2,
        sprite: 97,
        name: "Cetsu",
        scope: :shared,
        unique_name: "Cetsu#magum"
      }
    ]

  @rumor 2

  @impl true
  def on_talk(ctx) do
    if :erlang.band(get_char_var(ctx, :dmdswrd_Q2, 0), @rumor) != 0 do
      ctx
      |> mes("[Cetsu]")
      |> mes("I keep thinking about")
      |> mes("Grimtooth, and it occurred")
      |> mes("to me that the spell used to")
      |> mes("to endow that dagger with its")
      |> mes("strength probably isn't magic")
      |> mes("that we're familiar with.")
      |> next()
      |> mes("[Cetsu]")
      |> mes("There's all sorts of")
      |> mes("creepy stories going")
      |> mes("around. I even hear")
      |> mes("that the Grimtooth")
      |> mes("might have some")
      |> mes("sort of weird curse?")
      |> close()
    else
      ctx
      |> mes("[Cetsu]")
      |> mes("You know, there are")
      |> mes("stories of an incredibly")
      |> mes("powerful dagger that's")
      |> mes("stronger than steel.")
      |> mes("I think it was made")
      |> mes("out of ogre teeth?")
      |> next()
      |> mes("[Cetsu]")
      |> mes("Anyway, it wasn't just")
      |> mes("the ogre teeth that gave")
      |> mes("the dagger its power. I think")
      |> mes("it had to be enchanted with")
      |> mes("a special spell or something.")
      |> next()
      |> mes("[Cetsu]")
      |> mes("This dagger, the Grimtooth,")
      |> mes("can only be made by one person")
      |> mes("in the entire world. This guy used to live in Prontera, but then he")
      |> mes("moved away for some reason.")
      |> next()
      |> mes("[Cetsu]")
      |> mes("I wonder...")
      |> mes("Did he go into")
      |> mes("hiding? His weapons")
      |> mes("did seem to be pretty")
      |> mes("high in demand back then...")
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
