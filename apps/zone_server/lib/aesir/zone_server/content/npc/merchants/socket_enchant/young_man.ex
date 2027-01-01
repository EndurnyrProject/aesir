defmodule Aesir.ZoneServer.Content.Npc.Merchants.SocketEnchant.YoungMan do
  @moduledoc """
  Aspiring slot engineer who shares what he knows about adding slots to equipment.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Dev Team
    - Lupus
    - Toms
    - Evera
    - SinSloth
    - ultramage
    - L0ne_W0lf
    - Samuray22
    - Kisuka
    - Gepard
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/socket_enchant.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{name: "Young Man", scope: :shared, unique_name: "SocketMan", hidden_name: "dummy"},
      %{
        map: "prt_in",
        x: 31,
        y: 57,
        dir: 1,
        sprite: 97,
        name: "Young Man",
        scope: :shared,
        unique_name: "Young Man#prt"
      },
      %{
        map: "payon",
        x: 143,
        y: 143,
        dir: 7,
        sprite: 97,
        name: "Young Man",
        scope: :shared,
        unique_name: "Young Man#pay"
      },
      %{
        map: "morocc",
        x: 60,
        y: 42,
        dir: 3,
        sprite: 97,
        name: "Young Man",
        scope: :shared,
        unique_name: "Young Man#moc"
      },
      %{
        map: "lhz_in02",
        x: 269,
        y: 33,
        dir: 5,
        sprite: 97,
        name: "Young Man",
        scope: :shared,
        unique_name: "Young Man#lhz"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Young Man]")
    |> mes("I'm considering becoming a Slotting Engineer.")
    |> mes(
      "It's a new field where you can add Slots to equipment, and it'd be cool if I can work in such a lucrative career."
    )
    |> next()
    |> mes("[Young Man]")
    |> mes(
      "There's a huge element of luck involved in successfully adding Slots from what I can understand."
    )
    |> mes("You fail sometimes, but if you're super lucky, you can add two Slots.")
    |> mes("Crazy. Huh?")
    |> next()
    |> mes("[Young Man]")
    |> mes("But don't get too excited.")
    |> mes("Only certain equipment can handle the addition of two extra Slots.")
    |> mes("There's so much more I have to learn before I can even be an apprentice...")
    |> close()
  end
end
