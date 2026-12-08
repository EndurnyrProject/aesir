defmodule Aesir.ZoneServer.Mmo.Combat.CombatPermissionsTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.Relationship
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  @versus [:off, :gvg, {:gvg, true}, {:pvp, false, false}, {:pvp, true, true}]

  describe "blocked?/2" do
    test ":pvm blocks monster targets and :pvp player targets, the player itself included" do
      pvm = register_player(combat_bans: [:pvm])
      pvp = register_player(combat_bans: [:pvp])
      mob = mob()

      assert CombatPermissions.blocked?(pvm, mob)
      refute CombatPermissions.blocked?(pvm, pvp)
      assert CombatPermissions.blocked?({:player, pvm.unit_id}, mob)

      assert CombatPermissions.blocked?(pvp, pvm)
      assert CombatPermissions.blocked?(pvp, pvp)
      refute CombatPermissions.blocked?(pvp, mob)
    end

    test "a homunculus and a summon answer for their owner's ban" do
      owner = register_player(combat_bans: [:pvm])

      assert CombatPermissions.blocked?(homunculus(owner), mob())
      assert CombatPermissions.blocked?(summon(owner), mob())
    end

    test "a target resolves to its registered owner: homunculus, summon, skill unit" do
      source = register_player(combat_bans: [:pvp])
      owner = register_player([])
      trap_cell = skill_unit(:player, owner.unit_id)

      assert CombatPermissions.blocked?(source, homunculus(owner))
      assert CombatPermissions.blocked?(source, register_homunculus(owner))
      assert CombatPermissions.blocked?(source, summon(owner))
      assert CombatPermissions.blocked?(source, register_summon(owner))
      assert CombatPermissions.blocked?(source, CombatTarget.to_combatant(trap_cell))
      assert CombatPermissions.blocked?(source, {:skill_unit, trap_cell.cell_id})
    end

    test "an unregistered banned player, a monster source and immunity alone block nothing" do
      gone = register_player(combat_bans: [:pvm, :pvp])
      :ok = UnitRegistry.unregister_player(gone.unit_id, self())
      banned = register_player(combat_bans: [:pvm, :pvp])
      immune = register_player(attack_immune: true)

      refute CombatPermissions.blocked?(gone, mob())
      refute CombatPermissions.blocked?(mob(), banned)
      refute CombatPermissions.blocked?(immune, mob())
      refute CombatPermissions.blocked?(immune, immune)
    end
  end

  describe "immune?/2" do
    test "an immune player refuses a monster, another player and another player's units" do
      immune = register_player(attack_immune: true)
      other = register_player([])
      other_trap = CombatTarget.to_combatant(skill_unit(:player, other.unit_id))

      for source <- [mob(), other, homunculus(other), summon(other), other_trap] do
        assert CombatPermissions.immune?(source, immune)
      end

      assert CombatPermissions.immune?({:mob, 1}, {:player, immune.unit_id})
    end

    test "the immune player's own units are not refused, and its units are protected" do
      immune = register_player(attack_immune: true)
      trap_cell = skill_unit(:player, immune.unit_id)
      own_trap = CombatTarget.to_combatant(trap_cell)

      for source <- [immune, homunculus(immune), summon(immune), own_trap] do
        refute CombatPermissions.immune?(source, immune)
      end

      for target <- [
            homunculus(immune),
            register_homunculus(immune),
            summon(immune),
            register_summon(immune),
            own_trap,
            {:skill_unit, trap_cell.cell_id}
          ] do
        assert CombatPermissions.immune?(mob(), target)
      end
    end

    test "a monster target is never immune" do
      immune = register_player(attack_immune: true)

      refute CombatPermissions.immune?(immune, mob())
      refute CombatPermissions.immune?(mob(), mob())
    end
  end

  test "a unit whose owner logged out resolves to itself" do
    owner = register_player(combat_bans: [:pvm, :pvp], attack_immune: true)
    banned = register_player(combat_bans: [:pvp])
    trap_cell = skill_unit(:player, owner.unit_id)
    trap = CombatTarget.to_combatant(trap_cell)
    trap_ref = {:skill_unit, trap_cell.cell_id}

    assert CombatPermissions.blocked?(trap, mob())
    assert CombatPermissions.immune?(mob(), trap)
    assert CombatPermissions.blocked?(banned, trap)
    assert CombatPermissions.blocked?(banned, trap_ref)

    :ok = UnitRegistry.unregister_player(owner.unit_id, self())

    refute CombatPermissions.blocked?(trap, mob())
    refute CombatPermissions.immune?(mob(), trap)
    refute CombatPermissions.immune?(mob(), trap_ref)
    refute CombatPermissions.blocked?(banned, trap)
    refute CombatPermissions.blocked?(banned, trap_ref)
  end

  describe "a skill unit placed by a summon" do
    test "answers to the summon's owner, as source and as target" do
      owner = register_player(combat_bans: [:pvm], attack_immune: true)
      pvp = register_player(combat_bans: [:pvp])
      {:mob, summon_id} = register_summon(owner)
      trap_cell = skill_unit(:mob, summon_id)
      trap = CombatTarget.to_combatant(trap_cell)
      trap_ref = {:skill_unit, trap_cell.cell_id}

      assert CombatPermissions.blocked?(trap, mob())
      refute CombatPermissions.immune?(trap, owner)

      assert CombatPermissions.blocked?(pvp, trap)
      assert CombatPermissions.blocked?(pvp, trap_ref)
      assert CombatPermissions.immune?(mob(), trap)
      assert CombatPermissions.immune?(mob(), trap_ref)
    end

    test "answers to the summon once the owner logs out" do
      owner = register_player([])
      pvm = register_player(combat_bans: [:pvm])
      {:mob, summon_id} = register_summon(owner)
      trap_cell = skill_unit(:mob, summon_id)
      trap_ref = {:skill_unit, trap_cell.cell_id}

      refute CombatPermissions.blocked?(pvm, CombatTarget.to_combatant(trap_cell))
      refute CombatPermissions.blocked?(pvm, trap_ref)

      :ok = UnitRegistry.unregister_player(owner.unit_id, self())

      assert CombatPermissions.blocked?(pvm, CombatTarget.to_combatant(trap_cell))
      assert CombatPermissions.blocked?(pvm, trap_ref)
    end
  end

  describe "Relationship" do
    test "enemy?/3 is false under a ban and against an immune player in every versus context" do
      pvm = register_player(combat_bans: [:pvm])
      pvp = register_player(combat_bans: [:pvp])
      immune = register_player(attack_immune: true)
      stranger = register_player([])
      mob = mob()

      for versus <- @versus do
        assert Relationship.enemy?(stranger, mob, versus)
        refute Relationship.enemy?(pvm, mob, versus)
        assert Relationship.enemy?(mob, pvm, versus)
        refute Relationship.enemy?(mob, immune, versus)
        refute Relationship.enemy?(homunculus(stranger), immune, versus)
        assert Relationship.enemy?(immune, mob, versus)
      end

      for versus <- @versus -- [:off] do
        assert Relationship.enemy?(stranger, pvp, versus)
        refute Relationship.enemy?(pvp, stranger, versus)
        refute Relationship.enemy?(stranger, immune, versus)
      end
    end

    test "ally?/3 is false under a ban and unchanged against an immune player" do
      pvp = register_player(combat_bans: [:pvp], party_id: 7)
      pvm = register_player(combat_bans: [:pvm], party_id: 7)
      immune = register_player(attack_immune: true, party_id: 7)

      for versus <- [:off, :gvg] do
        refute Relationship.ally?(pvp, pvp, versus)
        refute Relationship.ally?(pvp, immune, versus)
        refute Relationship.ally?(pvp, homunculus(pvp), versus)
        assert Relationship.ally?(pvm, immune, versus)
        assert Relationship.ally?(immune, immune, versus)
      end
    end
  end

  defp register_player(attrs) do
    {party_id, attrs} = Keyword.pop(attrs, :party_id, 0)
    attrs = Keyword.update(attrs, :combat_bans, MapSet.new(), &MapSet.new/1)
    player = build(:player_state, attrs)
    :ok = UnitRegistry.register_player(player, self())
    build(:player_combatant, unit_id: player.character_id, party_id: party_id)
  end

  defp mob, do: build(:mob_combatant, unit_id: System.unique_integer([:positive]))

  defp homunculus(owner) do
    build(:player_combatant,
      unit_type: :homunculus,
      unit_id: System.unique_integer([:positive]),
      social_root: {:player, owner.unit_id},
      reward_root: {:player, owner.unit_id}
    )
  end

  defp register_homunculus(owner) do
    homunculus = build(:homunculus_state, owner_character_id: owner.unit_id)
    :ok = UnitRegistry.register_unit(:homunculus, homunculus.id, HomunculusState, homunculus)
    {:homunculus, homunculus.id}
  end

  defp summon(owner), do: owner |> summon_state() |> MobState.to_combatant()

  defp register_summon(owner) do
    summon = summon_state(owner)
    :ok = UnitRegistry.register_unit(:mob, summon.instance_id, MobState, summon)
    {:mob, summon.instance_id}
  end

  defp summon_state(owner) do
    build(:mob_state,
      instance_id: System.unique_integer([:positive]),
      owner_player_id: owner.unit_id
    )
  end

  defp skill_unit(caster_type, caster_id) do
    group = build(:skill_unit_group, caster_type: caster_type, caster_id: caster_id)
    :ok = Storage.insert(group)
    cell = build(:skill_unit_cell, group_id: group.group_id, map_name: "prontera", x: 1, y: 1)
    :ok = Storage.insert_cell(cell)
    cell
  end
end
