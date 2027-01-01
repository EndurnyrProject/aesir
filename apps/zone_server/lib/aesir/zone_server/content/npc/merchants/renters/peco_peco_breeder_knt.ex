defmodule Aesir.ZoneServer.Content.Npc.Merchants.Renters.PecoPecoBreederKnt do
  @moduledoc """
  Rents a Peco Peco to the Knight job line.

  ## Behavior

  - Requires Riding and an unmounted rider below the Rune Knight class ID.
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
        map: "prontera",
        x: 55,
        y: 350,
        dir: 5,
        sprite: 105,
        name: "Peco Peco Breeder",
        scope: :shared,
        unique_name: "Peco Peco Breeder#knt"
      }
    ]

  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Script.Rathena

  @price 2_500
  @riding 63

  @impl true
  def on_talk(ctx) do
    ctx = mes(ctx, "[Peco Peco Breeder]")

    if Rathena.job_id(base_job(ctx)) == Rathena.job_id(:knight) and
         Rathena.job_id(class(ctx)) < Rathena.job_id(:rune_knight) do
      offer(ctx)
    else
      ctx
      |> mes("I'm sorry, but these")
      |> mes("Peco Pecos are only")
      |> mes("available for Knights")
      |> mes("and Lord Knights.")
      |> close()
    end
  end

  defp offer(ctx) do
    {ctx, choice} =
      ctx
      |> mes("Welcome.")
      |> mes("Honorable Knight,")
      |> mes("would you like to rent")
      |> mes("a Peco Peco? The rental")
      |> mes("fee is #{@price} zeny.")
      |> next()
      |> select(["Rent Peco Peco", "Cancel"])

    case choice do
      1 ->
        rent(ctx)

      2 ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("I see.")
        |> mes("Well then,")
        |> mes("have a good day.")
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
        |> mes("Are you...")
        |> mes("bankrupt?")
        |> close()

      getskilllv(ctx, @riding) == 0 ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("I'm sorry, but you're")
        |> mes("not eligible for this")
        |> mes("service. Please go learn")
        |> mes("the Peco Peco Ride skill first.")
        |> close()

      checkoption(ctx, Option.id(:riding)) == 1 ->
        ctx
        |> mes("[Peco Peco Breeder]")
        |> mes("You're already")
        |> mes("mounted on a")
        |> mes("Peco Peco.")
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
