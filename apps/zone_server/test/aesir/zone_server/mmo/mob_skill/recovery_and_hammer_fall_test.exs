defmodule Aesir.ZoneServer.Mmo.MobSkill.RecoveryAndHammerFallTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Castability
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsHammerfall
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrStrecovery
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @recovery %{
    skill_id: 72,
    skill: "PR_STRECOVERY",
    level: 1,
    target: :friend,
    condition: %{type: :friendstatuson, value: :anybad}
  }

  test "Status Recovery finds a stunned friend, cures it and unlocks its target" do
    caster = mob(1001, 100)
    mob(1002, 102)
    stun(1002)
    assert :ok = Castability.check_by_id(72, :mob)
    assert :ok = Executor.execute(caster, @recovery)
    refute StatusStorage.has_status?(:mob, 1002, :sc_stun)
    assert_received {:"$gen_cast", {:ai, {:set_target, nil}}}
  end

  test "an undead friend keeps its body state and is blinded later by the monster" do
    caster = mob(1001, 100)
    mob(1002, 102, element: {:undead, 1})
    stun(1002)
    assert :ok = Executor.execute(caster, @recovery)
    assert StatusStorage.has_status?(:mob, 1002, :sc_stun)
    refute_received {:"$gen_cast", {:ai, {:set_target, nil}}}
    refute StatusStorage.has_status?(:mob, 1002, :sc_blind)
    assert_receive {:skill, {:deferred, PrStrecovery, payload}}, 1500
    duration = if GameMode.mode() == :renewal, do: 18_000, else: 30_000
    assert :ok = PrStrecovery.deferred(payload, %{caster | map_name: "geffen"})
    refute StatusStorage.has_status?(:mob, 1002, :sc_blind)

    expect(Resistance, :defend, fn %{status: :sc_blind, tick: ^duration, rate: 10_000}, _ ->
      {:ok, duration}
    end)

    assert :ok = PrStrecovery.deferred(payload, caster)

    assert %{source_type: :mob, source_id: 1001, val1: 1} =
             StatusStorage.get_status(:mob, 1002, :sc_blind)
  end

  for {level, radius, rate} <- [{3, 2, 5000}, {10, 12, 10_000}] do
    test "level #{level} Hammer Fall keeps the original enemies within #{radius} cells" do
      caster = mob(1001, 100) |> MobState.set_target(2001)
      mob(1002, 102)
      player(2001, 101)
      player(2002, 101 + unquote(radius))
      player(2003, 102 + unquote(radius))

      row = %{
        skill_id: 110,
        skill: "BS_HAMMERFALL",
        level: unquote(level),
        target: :target,
        condition: %{type: :always}
      }

      assert :ok = Executor.execute(caster, row)
      refute StatusStorage.has_status?(:player, 2001, :sc_stun)
      SpatialIndex.update_unit_position(:player, 2002, 130, 100, "prontera")
      SpatialIndex.update_unit_position(:player, 2003, 102, 100, "prontera")
      assert_receive {:skill, {:deferred, BsHammerfall, payload}}, 1500
      assert Enum.sort(payload.targets) == [{:player, 2001}, {:player, 2002}]
      assert :ok = BsHammerfall.deferred(payload, MobState.advance_deferred_epoch(caster))
      refute StatusStorage.has_status?(:player, 2001, :sc_stun)
      duration = if GameMode.mode() == :renewal, do: 4500, else: 5000

      expect(Resistance, :defend, 2, fn %{status: :sc_stun, tick: ^duration, rate: unquote(rate)},
                                        _ ->
        {:ok, duration}
      end)

      assert :ok = BsHammerfall.deferred(payload, caster)

      for id <- [2001, 2002] do
        assert %{source_type: :mob, source_id: 1001, val1: unquote(level)} =
                 StatusStorage.get_status(:player, id, :sc_stun)
      end
    end
  end

  defp stun(id) do
    assert :ok =
             Interpreter.apply_status(:mob, id, :sc_stun, duration: 5000, bypass_resistance: true)
  end

  defp mob(id, x, opts \\ []) do
    mob =
      build(:mob_state,
        instance_id: id,
        map_name: "prontera",
        x: x,
        y: 100,
        mob_data: TestMob.definition(opts)
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, 100, mob.map_name)
    mob
  end

  defp player(id, x) do
    player =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Hammer#{id}",
        class: 0,
        base_level: 1,
        hp: 100,
        sp: 100,
        last_map: "prontera",
        last_x: x,
        last_y: 100
      })

    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)
  end
end
