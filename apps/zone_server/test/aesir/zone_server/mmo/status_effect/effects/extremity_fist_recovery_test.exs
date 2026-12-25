defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ExtremityFistRecoveryTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusStorage

  alias Aesir.ZoneServer.Mmo.Skills.Monk.Formulas
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.ExtremityFistRecovery
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    stub(UnitRegistry, :get_unit_info, fn :player, player_id ->
      {:ok,
       %{
         unit_id: player_id,
         unit_type: :player,
         race: :human,
         element: :neutral,
         element_level: 1,
         boss_flag: false,
         size: :medium,
         stats: %{max_hp: 1_000, max_sp: 100, hp: 800, sp: 0, job_id: 15}
       }}
    end)

    stub(Resistance, :roll_success, fn _ -> true end)
    stub(Resistance, :roll_rate, fn _ -> true end)
    :ok
  end

  @tag game_mode: :renewal
  test "carries the verified Renewal recovery metadata" do
    metadata = ExtremityFistRecovery.metadata()

    assert ExtremityFistRecovery.id() == :sc_extremityfist
    assert metadata.duration == Formulas.asura_recovery_duration()
    assert metadata.duration == 3_000
    assert metadata.no_save
    assert metadata.no_dispel
    assert metadata.bypass_resistance
    assert :regen in metadata.calc_flags
    assert metadata.icon == :extremityfist
  end

  test "stops only a Monk-classed holder's natural SP regeneration" do
    entry = %StatusEntry{type: :sc_extremityfist, val1: 5, state: %{}}

    for monk <- [15, 4016] do
      assert ExtremityFistRecovery.modifiers(entry, %{target: %{job_id: monk}}) ==
               %{no_natural_sp_regen: true}
    end

    assert ExtremityFistRecovery.modifiers(entry, %{target: %{job_id: 8}}) == %{}
    assert ExtremityFistRecovery.modifiers(entry, %{target: %{}}) == %{}
  end

  test "blocks spirit-point regen for its full duration and clears on removal" do
    player_id = 7_100

    assert :ok =
             Interpreter.apply_status(:player, player_id, :sc_extremityfist,
               val1: 5,
               caster_id: player_id,
               duration: Formulas.asura_recovery_duration()
             )

    assert Interpreter.get_all_modifiers(:player, player_id) == %{no_natural_sp_regen: true}

    assert :ok = Interpreter.remove_status(:player, player_id, :sc_extremityfist)
    assert Interpreter.get_all_modifiers(:player, player_id) == %{}
  end

  test "Fury and Asura recovery follow the Monk link while they are active" do
    player_id = 7_101

    restriction =
      if GameMode.mode() == :renewal,
        do: %{natural_sp_interval_multiplier: 2},
        else: %{no_natural_sp_regen: true}

    for {status, unchanged, restricted} <- [
          {:sc_explosionspirits, %{critical: 200}, restriction},
          {:sc_extremityfist, %{}, %{no_natural_sp_regen: true}}
        ] do
      assert :ok =
               Interpreter.apply_status(:player, player_id, status,
                 val1: 5,
                 caster_id: player_id,
                 duration: 3_000
               )

      assert Interpreter.get_all_modifiers(:player, player_id) == Map.merge(unchanged, restricted)

      assert :ok =
               StatusStorage.apply_status(:player, player_id, :sc_spirit,
                 val2: SoulLink.skill_id(:monk),
                 duration: 10_000
               )

      assert Interpreter.get_all_modifiers(:player, player_id) == unchanged

      assert :ok = StatusStorage.remove_status(:player, player_id, :sc_spirit)
      assert Interpreter.get_all_modifiers(:player, player_id) == Map.merge(unchanged, restricted)
      assert :ok = Interpreter.remove_status(:player, player_id, status)
    end
  end

  @tag game_mode: :pre_renewal
  test "classic recovery lasts five minutes while the metadata default stays" do
    assert Formulas.asura_recovery_duration() == 300_000
    assert ExtremityFistRecovery.metadata().duration == 3_000
  end
end
