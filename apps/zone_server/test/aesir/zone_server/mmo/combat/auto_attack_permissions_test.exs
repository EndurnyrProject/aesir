defmodule Aesir.ZoneServer.Mmo.Combat.AutoAttackPermissionsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "a PvM ban refuses the player's and their homunculus's swings at a monster" do
    player = build(:player_state, combat_bans: MapSet.new([:pvm]))
    :ok = UnitRegistry.register_player(player, self())

    homunculus =
      build(:homunculus_state,
        world_gid: System.unique_integer([:positive]),
        owner_character_id: player.character_id,
        map_name: player.map_name,
        x: player.x,
        y: player.y
      )

    mob =
      build(:mob_state, instance_id: System.unique_integer([:positive]), x: player.x, y: player.y)

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    target = {:mob, mob.instance_id}

    assert {:error, :invalid_target} = AutoAttack.execute_attack(player.stats, player, target)
    assert {:error, :invalid_target} = AutoAttack.execute_homunculus_attack(homunculus, target)
  end

  test "a PvP ban, or the placer's immunity, refuses a swing at another player's Ice Wall or trap" do
    [placer, banned, bystander] =
      for attrs <- [[], [combat_bans: MapSet.new([:pvp])], []] do
        player =
          build(:player_state, [stats: %{progression: %{base_level: 1, job_level: 1}}] ++ attrs)

        player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
        :ok = UnitRegistry.register_player(player, self())
        player
      end

    stub(DamageApplication, :damage_skill_unit, fn _pid, _cell_id, _damage, _source -> :ok end)

    homunculus =
      build(:homunculus_state,
        world_gid: System.unique_integer([:positive]),
        owner_character_id: banned.character_id,
        map_name: banned.map_name,
        x: banned.x,
        y: banned.y
      )

    for cell_attrs <- [[hp: 400, max_hp: 400], [hp: 3_500, state: %{trap_target: true}]] do
      cell = skill_unit_cell(placer, cell_attrs)
      target = {:skill_unit, cell.cell_id}
      stub(CombatTarget, :resolve, fn _cell_id -> {:ok, self(), cell, :skill_unit} end)

      assert {:error, :invalid_target} = AutoAttack.execute_attack(banned.stats, banned, target)
      assert {:error, :invalid_target} = AutoAttack.execute_homunculus_attack(homunculus, target)
      assert :ok = AutoAttack.execute_attack(bystander.stats, bystander, target)

      :ok = UnitRegistry.put_combat_flags(placer.character_id, self(), MapSet.new([:immune]))

      assert {:error, :invalid_target} =
               AutoAttack.execute_attack(bystander.stats, bystander, target)

      assert :ok = AutoAttack.execute_attack(placer.stats, placer, target)

      :ok = UnitRegistry.put_combat_flags(placer.character_id, self(), MapSet.new())
    end
  end

  defp skill_unit_cell(placer, attrs) do
    group = build(:skill_unit_group, caster_type: :player, caster_id: placer.character_id)
    :ok = Storage.insert(group)

    cell =
      build(
        :skill_unit_cell,
        [group_id: group.group_id, map_name: placer.map_name, x: placer.x, y: placer.y] ++ attrs
      )

    :ok = Storage.insert_cell(cell)
    cell
  end
end
