defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnMaster do
  @moduledoc """
  Master of the inn in Veins.

  ## Behavior

  - Saves the respawn point at the inn.
  - Rents a room for 5,000 zeny, restoring all HP and SP before showing the guest in.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Darkchild
    - Playtester
    - kobra_k88
    - erKURITA
    - L0ne_W0lf
    - Samuray22
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "ve_in",
        x: 157,
        y: 219,
        dir: 5,
        sprite: 709,
        name: "Inn Master",
        scope: :shared,
        unique_name: "Inn Master#Receptionist"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Inn Master]")
      |> mes("Good day~")
      |> mes("Welcome to the")
      |> mes("most comfortable")
      |> mes("inn here in Veins~")
      |> next()
      |> select(["Save", "Take a Rest -> 5000 zeny", "Quit"])

    case choice do
      1 -> save_respawn(ctx)
      2 -> ctx |> mes("[Inn Master]") |> rest()
      3 -> ctx |> mes("[Inn Master]") |> mes("Please come again.") |> close()
      _ -> ctx
    end
  end

  defp save_respawn(ctx) do
    ctx
    |> mes("[Inn Master]")
    |> mes("Your Respawn Point")
    |> mes("has been saved in Veins.")
    |> mes("Enjoy your stay in town~")
    |> savepoint("ve_in", 157, 209)
    |> close()
  end

  defp rest(ctx) do
    if zeny(ctx) < 5000 do
      ctx
      |> mes("I'm sorry, but I don't")
      |> mes("think you have enough")
      |> mes("money to check in. The")
      |> mes("service charge is 5,000 zeny.")
      |> close()
    else
      ctx
      |> mes("Enjoy your stay~")
      |> close2()
      |> pay_zeny(5000)
      |> percent_heal(hp: 100, sp: 100)
      |> warp("ve_in", 184, 228)
    end
  end
end
