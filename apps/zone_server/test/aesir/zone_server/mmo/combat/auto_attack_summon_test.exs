defmodule Aesir.ZoneServer.Mmo.Combat.AutoAttackSummonTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.Renewal
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    stub(MobSession, :apply_damage, fn _pid, _damage, _source, _hit_info -> :ok end)
    :ok
  end

  test "off versus ground a renewal player's swing on a Flora is refused, the owner's too" do
    stub(Mechanics, :mob_formulas, fn -> Renewal end)

    owner = player()
    bystander = player()
    target = mob_target(owner, owner_player_id: owner.character_id, summon_kind: :flora)

    assert {:error, :invalid_target} =
             AutoAttack.execute_attack(bystander.stats, bystander, target)

    assert {:error, :invalid_target} = AutoAttack.execute_attack(owner.stats, owner, target)
  end

  test "a pre-renewal player's swing on a Flora is accepted, the owner's too" do
    stub(Mechanics, :mob_formulas, fn -> PreRenewal end)

    owner = player()
    bystander = player()
    target = mob_target(owner, owner_player_id: owner.character_id, summon_kind: :flora)

    assert :ok = AutoAttack.execute_attack(bystander.stats, bystander, target)
    assert :ok = AutoAttack.execute_attack(owner.stats, owner, target)
  end

  test "a player's swing on an ordinary monster is accepted" do
    player = player()
    target = mob_target(player, [])

    assert :ok = AutoAttack.execute_attack(player.stats, player, target)
  end

  defp player do
    player = build(:player_state, stats: %{progression: %{base_level: 1, job_level: 1}})
    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_player(player, self())
    player
  end

  defp mob_target(player, attrs) do
    mob =
      build(
        :mob_state,
        [
          instance_id: System.unique_integer([:positive]),
          map_name: player.map_name,
          x: player.x,
          y: player.y
        ] ++ attrs
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    {:mob, mob.instance_id}
  end
end
