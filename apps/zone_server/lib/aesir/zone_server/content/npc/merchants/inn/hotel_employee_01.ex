defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.HotelEmployee01 do
  @moduledoc """
  Receptionist of the Royal Dragon hotel in Lighthalzen.

  ## Behavior

  - Saves the respawn point at the hotel.
  - Rents a room for 5,000 zeny: the guest is moved there, fully healed and blessed.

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
        map: "lhz_in02",
        x: 230,
        y: 284,
        dir: 4,
        sprite: 86,
        name: "Hotel Employee",
        scope: :shared,
        unique_name: "Hotel Employee#01"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Hotel Employee]")
      |> mes("Welcome to")
      |> mes("the Royal Dragon,")
      |> mes("where you can find the")
      |> mes("finest accomodations")
      |> mes("and the best service.")
      |> next()
      |> select(["Save Point", "Rest - 5,000 zeny", "Cancel"])

    case choice do
      1 -> save_respawn(ctx)
      2 -> rest(ctx)
      3 -> farewell(ctx)
      _ -> ctx
    end
  end

  defp save_respawn(ctx) do
    ctx
    |> savepoint("lhz_in02", 209, 275)
    |> mes("[Hotel Employee]")
    |> mes("Thank you, your")
    |> mes("Respawn Point has")
    |> mes("been saved here in")
    |> mes("the Royal Dragon.")
    |> close()
  end

  defp rest(ctx) do
    if zeny(ctx) < 5000 do
      ctx
      |> mes("[Hotel Employee]")
      |> mes("I'm sorry, but")
      |> mes("you need 5,000 zeny")
      |> mes("in order to check in.")
      |> close()
    else
      ctx
      |> pay_zeny(5000)
      |> mes("[Hotel Employee]")
      |> mes("Thank you~")
      |> mes("I hope you enjoy")
      |> mes("your stay in the")
      |> mes("Royal Dragon.")
      |> close2()
      |> warp("lhz_in02", 219, 150)
      |> percent_heal(hp: 100, sp: 100)
      |> npcskill(34, 10, 99, 99)
    end
  end

  defp farewell(ctx) do
    ctx
    |> mes("[Hotel Employee]")
    |> mes("Thank you and")
    |> mes("have a nice day.")
    |> close()
  end
end
