defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectMageLineTest do
  @moduledoc """
  The no-damage effect of the Mage line: the endows report whether their status
  started, the element changes only show on a monster when a player casts them,
  and Mind Breaker reports whether its roll started the status.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.Skills.Professor.PfMindbreaker
  alias Aesir.ZoneServer.Mmo.Skills.Sage.Endow
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaElementfire
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFlamelauncher
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @caster %PlayerState{
    character_id: 9_301,
    map_name: "prontera",
    x: 100,
    y: 100,
    stats: %PlayerStats{}
  }
  @mob_id 9_401

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:broadcast, packet})
      :ok
    end)

    :ok
  end

  defp register_mob(mob_id) do
    {:ok, definition} = Mobs.by_id(1002)

    spawn = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5000,
      spawn_area: %MobSpawn.SpawnArea{x: 100, y: 100, xs: 0, ys: 0}
    }

    mob = MobState.new(mob_id, definition, spawn, "prontera", 101, 100)
    :ok = UnitRegistry.register_unit(:mob, mob_id, MobState, mob, self())
    mob
  end

  defp effects do
    receive do
      {:broadcast, %SkillEffect{} = effect} -> [effect | effects()]
    after
      0 -> []
    end
  end

  defp endow(level, roll) do
    stub(PlayerStats, :weapon_type, fn _equipment -> :one_handed_sword end)

    Endow.cast(
      @caster,
      {:unit, @caster.character_id},
      level,
      SaFlamelauncher.definition(),
      :sc_fireweapon,
      rng: fn 100 -> roll end
    )
  end

  for mode <- [:renewal, :pre_renewal] do
    @tag game_mode: mode
    test "an endow shows its start result (#{mode})" do
      stub(StatusInterpreter, :apply_status, fn :player, 9_301, :sc_fireweapon, _params -> :ok end)

      assert endow(1, 70) == {:ok, @caster}

      assert [%SkillEffect{skill_id: 280, level: 1, src_id: 9_301, target_id: 9_301, result: 1}] =
               effects()
    end

    @tag game_mode: mode
    test "an endow whose status is refused shows result 0 (#{mode})" do
      stub(StatusInterpreter, :apply_status, fn :player, 9_301, :sc_fireweapon, _params ->
        {:error, :blocked}
      end)

      endow(1, 70)

      assert [%SkillEffect{skill_id: 280, result: 0}] = effects()
    end

    @tag game_mode: mode
    test "an endow on a bare-handed target shows result 0 (#{mode})" do
      stub(PlayerStats, :weapon_type, fn _equipment -> :fist end)
      reject(&StatusInterpreter.apply_status/4)

      assert Endow.cast(
               @caster,
               {:unit, @caster.character_id},
               2,
               SaFlamelauncher.definition(),
               :sc_fireweapon
             ) == {:failed, @caster, :bare_handed}

      assert [%SkillEffect{skill_id: 280, level: 2, target_id: 9_301, result: 0}] = effects()
    end

    @tag game_mode: mode
    test "an endow on the caster's Homunculus starts the status on the Homunculus (#{mode})" do
      expect(StatusInterpreter, :apply_status, fn :homunculus, 9_501, :sc_fireweapon, _params ->
        :ok
      end)

      assert Endow.cast(
               @caster,
               {:unit, {:homunculus, 9_501}},
               1,
               SaFlamelauncher.definition(),
               :sc_fireweapon,
               rng: fn 100 -> 70 end
             ) == {:ok, @caster}

      assert [%SkillEffect{skill_id: 280, src_id: 9_301, target_id: 9_501, result: 1}] = effects()
    end

    @tag game_mode: mode
    test "an element change by a player on a player shows nothing (#{mode})" do
      target = %PlayerState{@caster | character_id: 9_302, x: 101}
      :ok = UnitRegistry.register_unit(:player, 9_302, PlayerState, target, self())
      reject(&StatusInterpreter.apply_status/4)

      assert SaElementfire.cast(@caster, {:unit, 9_302}, 1, SaElementfire.definition()) ==
               {:ok, @caster}

      assert effects() == []
    end

    @tag game_mode: mode
    test "an element change by a player on a monster shows the start result (#{mode})" do
      register_mob(@mob_id)
      stub(StatusInterpreter, :apply_status, fn :mob, @mob_id, _status, _params -> :ok end)

      SaElementfire.cast(@caster, {:unit, @mob_id}, 1, SaElementfire.definition())

      assert [%SkillEffect{skill_id: 1018, src_id: 9_301, target_id: @mob_id, result: 1}] =
               effects()
    end

    @tag game_mode: mode
    test "Mind Breaker shows whether its roll started the status (#{mode})" do
      register_mob(@mob_id)

      stub(StatusInterpreter, :apply_status, fn :mob, @mob_id, :sc_mindbreaker, _params -> :ok end)

      stub(MobSession, :interrupt_cast, fn _pid -> {:error, :not_casting} end)
      stub(MobSession, :set_target, fn _pid, _target -> :ok end)
      definition = PfMindbreaker.definition()

      assert PfMindbreaker.cast(@caster, {:unit, @mob_id}, 1, definition, rng: fn 100 -> 60 end) ==
               {:ok, @caster}

      assert [%SkillEffect{skill_id: 402, level: 1, target_id: @mob_id, result: 1}] = effects()

      assert PfMindbreaker.cast(@caster, {:unit, @mob_id}, 1, definition, rng: fn 100 -> 61 end) ==
               {:failed, @caster, :failed, :spare_items}

      assert [%SkillEffect{skill_id: 402, level: 1, target_id: @mob_id, result: 0}] = effects()
    end

    @tag game_mode: mode
    test "a monster casting Mind Breaker shows one effect (#{mode})" do
      register_mob(@mob_id)
      caster = register_mob(@mob_id + 1)

      stub(StatusInterpreter, :apply_status, fn :mob, @mob_id, :sc_mindbreaker, _params -> :ok end)

      stub(MobSession, :interrupt_cast, fn _pid -> {:error, :not_casting} end)
      stub(MobSession, :set_target, fn _pid, _target -> :ok end)

      assert PfMindbreaker.mob_cast(
               caster,
               {:unit, :mob, @mob_id},
               5,
               PfMindbreaker.definition(),
               %{}
             ) ==
               :ok

      assert [%SkillEffect{skill_id: 402, level: 5, src_id: src_id, target_id: @mob_id}] =
               effects()

      assert src_id == @mob_id + 1
    end
  end

  @tag game_mode: :pre_renewal
  test "an endow that breaks the weapon shows result 0" do
    reject(&StatusInterpreter.apply_status/4)

    assert endow(1, 71) == {:failed, @caster, :endow_failed}

    assert [%SkillEffect{skill_id: 280, level: 1, src_id: 9_301, target_id: 9_301, result: 0}] =
             effects()
  end
end
