defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.HotelEmployeeEin do
  @moduledoc """
  Receptionist of the Einbroch Hotel.

  ## Behavior

  - Saves the respawn point at the hotel.
  - Rents a room for 5,000 zeny, restoring all HP and SP before showing the guest in.
  - Gives Mr. Defru Ark's room number, instead of the hotel services, on the matching quest step.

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
        map: "ein_in01",
        x: 206,
        y: 224,
        dir: 3,
        sprite: 855,
        name: "Hotel Employee",
        scope: :shared,
        unique_name: "Hotel Employee#ein"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> mes("[Hotel Employee]")
      |> mes("Good day, welcome to the")
      |> mes("Einbroch Hotel. The staff is")
      |> mes("always striving to accommodate")
      |> mes("our guests with the highest")
      |> mes("standards in cleanliness,")
      |> mes("service and convenience~")
      |> next()

    if get_char_var(ctx, :kain_ticket, 0) == 5,
      do: direct_to_defru_ark(ctx),
      else: offer_services(ctx)
  end

  defp direct_to_defru_ark(ctx) do
    ctx
    |> mes("[Hotel Employee]")
    |> mes("Are you looking")
    |> mes("for Mr. Defru Ark?")
    |> mes("Oh right, he did mention")
    |> mes("waiting for some package")
    |> mes("from the Airport. Now let")
    |> mes("me pull up that information...")
    |> next()
    |> mes("[Hotel Employee]")
    |> mes("Ah, here we are.")
    |> mes("Mr. Defru Ark is")
    |> mes("staying in Room 201.")
    |> next()
    |> mes("[Hotel Employee]")
    |> mes("Have a good day.")
    |> close()
  end

  defp offer_services(ctx) do
    {ctx, choice} = select(ctx, ["Save", "Take Rest - 5,000 zeny", "Cancel"])

    case choice do
      1 -> save_respawn(ctx)
      2 -> rest(ctx)
      3 -> farewell(ctx)
      _ -> ctx
    end
  end

  defp save_respawn(ctx) do
    ctx
    |> mes("[Hotel Employee]")
    |> mes("Your Respawn Point")
    |> mes("has been saved here")
    |> mes("in the Einbroch Hotel.")
    |> mes("Thank you, and please")
    |> mes("come again.")
    |> close2()
    |> savepoint("ein_in01", 200, 224)
  end

  defp rest(ctx) do
    if zeny(ctx) < 5000 do
      ctx
      |> mes("[Hotel Employee]")
      |> mes("I'm sorry, but the")
      |> mes("accommodation fee is")
      |> mes("5,000 zeny. Next time,")
      |> mes("please make sure that you")
      |> mes("bring enough zeny, okay?")
      |> close()
    else
      ctx
      |> mes("[Hotel Employee]")
      |> mes("Thank you.")
      |> mes("Please enjoy")
      |> mes("your rest~")
      |> close2()
      |> pay_zeny(5000)
      |> percent_heal(hp: 100, sp: 100)
      |> warp("ein_in01", 272, 167)
    end
  end

  defp farewell(ctx) do
    ctx
    |> mes("[Hotel Employee]")
    |> mes("Thank you and")
    |> mes("please come again~")
    |> close()
  end
end
