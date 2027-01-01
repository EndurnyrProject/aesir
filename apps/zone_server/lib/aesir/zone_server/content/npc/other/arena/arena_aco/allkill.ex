defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Allkill do
  @moduledoc """
  Clears the Acolyte Arena stage.

  ## Behavior

  - Runs before each course starts and when the reward staff finishes recording a run.
  - Removes the monsters of both courses, closes the rooms, the gates and the reward room
    exit, then stops the timers.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  - Fixed the sixth room of the Priest and Monk course: the original resets every monster
    group except `force_06ex#pri`, so its Permeters stayed for the next run after a failure.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "allkill", scope: :shared, unique_name: "allkill#aco"}]

  @monsters ~w(
    force_01mob#aco force_02mob#aco force_03mob#aco force_05mob#aco
    force_06mob#aco force_07mob#aco force_09mob#aco
    force_01mob#pri force_02mob#pri force_03mob#pri force_04mob#pri force_05mob#pri
    force_06mob#pri force_07mob#pri force_09mob#pri force_05ex#pri force_06ex#pri
  )

  @rooms_and_gates ~w(
    force_01start#aco force_02start#aco force_03start#aco force_04start#aco force_05start#aco
    force_06start#aco force_07start#aco force_08start#aco force_09start#aco
    force_01start#pri force_02start#pri force_03start#pri force_04start#pri force_05start#pri
    force_06start#pri force_07start#pri force_08start#pri force_09start#pri
    force_01_02#aco force_02_03#aco force_03_04#aco force_04_05#aco
    force_05_06#aco force_06_07#aco force_07_08#aco force_08_09#aco
    force_exit#aco arn_warp_aco
  )

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx) do
    ctx = Enum.reduce(@monsters, ctx, &donpcevent(&2, "#{&1}::OnReset"))

    @rooms_and_gates
    |> Enum.reduce(ctx, &disablenpc(&2, &1))
    |> donpcevent("Trocco#aco1::OnTimerOff")
    |> donpcevent("Trocco#aco2::OnTimerOff")
    |> donpcevent("#arn_timer_aco::OnStop")
  end
end
