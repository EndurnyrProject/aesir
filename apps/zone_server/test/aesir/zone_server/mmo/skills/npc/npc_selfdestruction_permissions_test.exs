defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcSelfdestructionPermissionsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcSelfdestruction
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()
    stub(MapFlags, :versus?, fn "prontera" -> false end)

    stub(SkillAttack, :execute_misc_splash, fn _caster, _center, _radius, opts ->
      send(test_pid, {:authorize, opts[:authorize]})
      []
    end)

    :ok
  end

  test "a Marine Sphere whose owner may not fight monsters strikes no monster off versus ground" do
    monster = MobState.to_combatant(build(:mob_state, instance_id: 7001))

    assert sphere_strikes?(register_player(%{}), monster)
    refute sphere_strikes?(register_player(%{combat_bans: MapSet.new([:pvm])}), monster)
  end

  test "a Marine Sphere whose owner may not fight monsters strikes no monster on versus ground" do
    stub(MapFlags, :versus?, fn "prontera" -> true end)
    monster = MobState.to_combatant(build(:mob_state, instance_id: 7001))

    assert sphere_strikes?(register_player(%{}), monster)
    refute sphere_strikes?(register_player(%{combat_bans: MapSet.new([:pvm])}), monster)
  end

  test "a Marine Sphere whose owner may not fight players spares players and the owner's summons" do
    free = register_player(%{})
    banned = register_player(%{combat_bans: MapSet.new([:pvp])})
    player = build(:player_combatant, unit_id: register_player(%{}))

    assert sphere_strikes?(free, own_summon(free))
    refute sphere_strikes?(banned, own_summon(banned))

    stub(MapFlags, :versus?, fn "prontera" -> true end)

    assert sphere_strikes?(free, player)
    assert sphere_strikes?(free, own_summon(free))
    refute sphere_strikes?(banned, player)
    refute sphere_strikes?(banned, own_summon(banned))
  end

  test "an ordinary monster's blast spares an attack-immune player" do
    assert monster_strikes?(build(:player_combatant, unit_id: register_player(%{})))

    refute monster_strikes?(
             build(:player_combatant, unit_id: register_player(%{attack_immune: true}))
           )
  end

  test "the blast spares a spawn-invincible player" do
    invincible = register_player(%{invincible_timer: make_ref()})

    assert monster_strikes?(build(:player_combatant, unit_id: register_player(%{})))
    refute monster_strikes?(build(:player_combatant, unit_id: invincible))
  end

  test "an ordinary monster's blast spares a GM-invisible player" do
    invisible = register_player(%{option: Option.id(:invisible)})

    refute monster_strikes?(build(:player_combatant, unit_id: invisible))
  end

  defp sphere_strikes?(owner_id, target) do
    sphere =
      build(:mob_state,
        instance_id: 7002,
        hp: 200,
        owner_player_id: owner_id,
        summon_kind: :sphere
      )

    strikes?(sphere, target)
  end

  defp monster_strikes?(target),
    do: strikes?(build(:mob_state, instance_id: 7003, hp: 100), target)

  defp strikes?(caster, target) do
    {:ok, _caster} = NpcSelfdestruction.cast(caster, :self, 1, NpcSelfdestruction.definition())

    assert_received {:authorize, authorize}
    authorize.(MobState.to_combatant(caster), target)
  end

  defp own_summon(owner_id) do
    summon =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        owner_player_id: owner_id
      )

    :ok = UnitRegistry.register_unit(:mob, summon.instance_id, MobState, summon, self())
    on_exit(fn -> UnitRegistry.unregister_unit(:mob, summon.instance_id) end)
    MobState.to_combatant(summon)
  end

  defp register_player(attrs) do
    id = System.unique_integer([:positive])

    player =
      PlayerStateFixture.build(
        Map.merge(%{character_id: id, map_name: "prontera", stats: %{}}, attrs)
      )

    :ok = UnitRegistry.register_player(player, self())
    on_exit(fn -> UnitRegistry.unregister_player(id, self()) end)
    id
  end
end
