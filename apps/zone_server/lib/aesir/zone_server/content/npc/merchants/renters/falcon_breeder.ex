defmodule Aesir.ZoneServer.Content.Npc.Merchants.Renters.FalconBreeder do
  @moduledoc """
  Rents a Falcon to the Hunter job line.

  ## Behavior

  - Requires Falcon Mastery and no active falcon or warg.
  - Charges 2,500 Zeny only after all rental checks pass.

  ## Credits

  - Original from rAthena, authors and contributors:
    - kobra_k88, Lupus, Nexon, Komurka, Poki#3, L0ne_W0lf, Masao, Euphy and Daegaladh

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "hu_in01",
        x: 381,
        y: 304,
        dir: 5,
        sprite: 105,
        name: "Falcon Breeder",
        scope: :shared,
        unique_name: "Falcon Breeder#hnt"
      }
    ]

  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Script.Rathena

  @price 2_500
  @falcon_mastery 127

  @impl true
  def on_talk(ctx) do
    ctx = mes(ctx, "[Falcon Breeder]")

    cond do
      Rathena.job_id(base_job(ctx)) != Rathena.job_id(:hunter) ->
        ctx
        |> mes("Young fool!")
        |> mes("Falcons can only")
        |> mes("be used by Hunters")
        |> mes("and Snipers, capish?")
        |> mes("...Heh heh, jealous?")
        |> close()

      has_warg?(ctx) ->
        dismiss_warg(ctx)

      true ->
        offer(ctx)
    end
  end

  defp has_warg?(ctx) do
    checkoption(ctx, Bitwise.bor(Option.id(:wug), Option.id(:wugrider))) == 1
  end

  defp dismiss_warg(ctx) do
    ctx
    |> mes("Um...")
    |> mes("You can't rent a Falcon")
    |> mes("until you dismiss your warg first!")
    |> close()
  end

  defp offer(ctx) do
    {ctx, choice} =
      ctx
      |> mes("Do you need a Falcon?")
      |> mes("You can rent your own")
      |> mes("trusty bird of prey for a")
      |> mes("fee of just #{@price} zeny~")
      |> next()
      |> select(["Rent Falcon", "Cancel"])

    case choice do
      1 ->
        rent(ctx)

      2 ->
        ctx
        |> mes("[Falcon Breeder]")
        |> mes("W-wait, where're")
        |> mes("you goin'? These")
        |> mes("Falcons are top notch,")
        |> mes("I guarantee it! C'mon, yo~")
        |> close()

      _ ->
        ctx
    end
  end

  defp rent(ctx) do
    cond do
      has_warg?(ctx) ->
        ctx |> mes("[Falcon Breeder]") |> dismiss_warg()

      zeny(ctx) < @price ->
        ctx
        |> mes("[Falcon Breeder]")
        |> mes("What is this?")
        |> mes("You don't have")
        |> mes("enough zeny?!")
        |> mes("You better start")
        |> mes("hunting money")
        |> mes("instead of monsters~")
        |> close()

      getskilllv(ctx, @falcon_mastery) == 0 ->
        ctx
        |> mes("[Falcon Breeder]")
        |> mes("Gosh~")
        |> mes("Go learn how to")
        |> mes("manage a Falcon")
        |> mes("first! I can't rent one")
        |> mes("to you if you can't")
        |> mes("handle it, you know.")
        |> close()

      checkfalcon(ctx) == 1 ->
        ctx
        |> mes("[Falcon Breeder]")
        |> mes("Um...")
        |> mes("You already have")
        |> mes("a Falcon. It's right")
        |> mes("there, can't you see it?")
        |> close()

      true ->
        ctx |> pay_zeny(@price) |> setfalcon(true) |> close()
    end
  end
end
