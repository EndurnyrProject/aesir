defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.HotelKeeper do
  @moduledoc """
  Keeper of the Brasilis Hotel.

  ## Behavior

  - Saves the respawn point at the hotel after a confirmation.
  - Rents a room for 5,000 zeny, checking the guest's zeny again once the dialogue closes, then
    restores all HP and SP and shows the guest in.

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
        map: "bra_in01",
        x: 27,
        y: 24,
        dir: 3,
        sprite: 478,
        name: "Hotel Keeper",
        scope: :shared,
        unique_name: "Hotel Keeper#bra1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Hotel Keeper]")
      |> mes("Welcome to the beautiful Brasilis Hotel.")
      |> next()
      |> select(["Save", "Rest -5000 zeny", "Cancel"])

    case choice do
      1 -> confirm_save(ctx)
      2 -> rest(ctx)
      3 -> close(ctx)
      _ -> ctx
    end
  end

  defp confirm_save(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Hotel Keeper]")
      |> mes("Do you want to save here at the Brasilis Hotel?")
      |> next()
      |> select(["No thank you.", "Absolutely."])

    case choice do
      1 -> ctx |> mes("[Hotel Keeper]") |> mes("Ok then, enjoy your stay.") |> close()
      2 -> save_respawn(ctx)
      _ -> ctx
    end
  end

  defp save_respawn(ctx) do
    ctx
    |> mes("[Hotel Keeper]")
    |> mes(
      "Your respawn has been saved here at the hotel. I hope that you enjoy your stay here in Brasilis."
    )
    |> savepoint("bra_in01", 144, 69)
    |> close()
  end

  defp rest(ctx) do
    if zeny(ctx) < 5000 do
      ctx
      |> mes("[Hotel Keeper]")
      |> mes("I'm sorry, but the service charge is 5,000 zeny per night.")
      |> close()
    else
      ctx
      |> mes("[Hotel Keeper]")
      |> mes("I will show you a great room.")
      |> close2()
      |> check_in()
    end
  end

  defp check_in(ctx) do
    if zeny(ctx) < 5000 do
      ctx
    else
      ctx
      |> pay_zeny(5000)
      |> percent_heal(hp: 100, sp: 100)
      |> warp("bra_in01", 144, 69)
    end
  end
end
