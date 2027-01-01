defmodule Aesir.ZoneServer.Content.Npc.Merchants.Renters.PecoPecoBreederCru do
  @moduledoc """
  Rents a Peco Peco to the Crusader job line.

  ## Behavior

  - Requires Riding and an unmounted rider below the Rune Knight class ID.
  - Charges 3,500 Zeny only after all rental checks pass.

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
        map: "prontera",
        x: 232,
        y: 318,
        dir: 3,
        sprite: 105,
        name: "Peco Peco Breeder",
        scope: :shared,
        unique_name: "Peco Peco Breeder#cru"
      }
    ]

  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Script.Rathena

  @price 3_500
  @riding 63

  @impl true
  def on_talk(ctx) do
    ctx = mes(ctx, "[Peco Peco Breeder]")

    if Rathena.job_id(base_job(ctx)) == Rathena.job_id(:crusader) and
         Rathena.job_id(class(ctx)) < Rathena.job_id(:rune_knight) do
      offer(ctx)
    else
      ctx
      |> mes("What can I do for you?")
      |> mes("Please be aware that")
      |> mes("this Peco Peco rental")
      |> mes("service is strictly for")
      |> mes("Crusaders and Paladins.")
      |> close()
    end
  end

  defp offer(ctx) do
    {ctx, choice} =
      ctx
      |> mes(if upper(ctx) == 1, do: "Welcome, Paladin.", else: "Welcome, Crusader.")
      |> mes("We have a special")
      |> mes("Peco Peco prepared")
      |> mes("for you. To rent one")
      |> mes("will cost #{@price} zeny.")
      |> next()
      |> select(["Rent a PecoPeco", "Quit"])

    case choice do
      1 ->
        rent(ctx)

      2 ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("See you around.")
        |> close()

      _ ->
        ctx
    end
  end

  defp rent(ctx) do
    cond do
      zeny(ctx) < @price ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("You do not")
        |> mes("have enough zeny.")
        |> mes("If you would like")
        |> mes("a Peco Peco please")
        |> mes("bring #{@price} zeny...")
        |> close()

      getskilllv(ctx, @riding) == 0 ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("You must first learn")
        |> mes("to ride a PecoPeco before")
        |> mes("I can rent one to you.")
        |> close()

      checkoption(ctx, Option.id(:riding)) == 1 ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("You are already")
        |> mes("mounted on a Peco Peco.")
        |> close()

      ismounting(ctx) == 1 ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("Please remove your cash mount.")
        |> close()

      true ->
        ctx |> pay_zeny(@price) |> set_riding(true) |> close()
    end
  end
end
