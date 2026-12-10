defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcRevengeTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "revenge_test"
  @row %{
    skill: "NPC_REVENGE",
    skill_id: 333,
    state: :idle,
    level: 1,
    rate: 10_000,
    cast_time: 0,
    delay: 0,
    cancelable: false,
    target: :target,
    condition: %{type: :masterattacked, value: 0},
    emotion: nil
  }

  setup :setup_ets_tables

  test "a plant locks onto a monster attacking its owner, with the provoke flag" do
    {owner, plant} = plant_and_owner()
    target = attacker(owner, owner.x + 1, owner.y)

    assert plant.target_ref != target
    assert {:ok, %{target_ref: ^target, provoke_flag: ^target}} = Executor.execute(plant, @row)
  end

  test "a slave of a monster master locks onto that master's attacker" do
    master = build(:mob_state, instance_id: System.unique_integer([:positive]), map_name: @map)
    slave = slave_of(master)

    attacker =
      build(:player_state,
        map_name: @map,
        x: master.x + 1,
        y: master.y,
        casting: %{target: {:unit, {:mob, master.instance_id}}}
      )

    publish({:mob, master.instance_id}, master)
    publish({:player, attacker.character_id}, attacker)
    target = {:player, attacker.character_id}

    assert {:ok, %{target_ref: ^target, provoke_flag: ^target, aggressive: false}} =
             Executor.execute(slave, @row)
  end

  test "a slave of a monster master locks onto a player's plant attacking that master" do
    master = build(:mob_state, instance_id: System.unique_integer([:positive]), map_name: @map)
    publish({:mob, master.instance_id}, master)
    slave = slave_of(master)
    owner = build(:player_state, map_name: @map)
    publish({:player, owner.character_id}, owner)

    plant =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        map_name: @map,
        x: master.x + 1,
        y: master.y,
        owner_player_id: owner.character_id,
        summon_kind: :flora,
        attack_target: {:mob, master.instance_id}
      )

    target = {:mob, plant.instance_id}
    publish(target, plant)

    assert {:ok, %{target_ref: ^target, provoke_flag: ^target}} = Executor.execute(slave, @row)
  end

  test "a caster that cannot attack keeps its target and aggression but stamps the provoke flag, and the Revenge cast still succeeds" do
    {owner, plant} = plant_and_owner([])
    plant = %{plant | aggressive: true}
    current_target = plant.target_ref
    provoker = attacker(owner, owner.x + 1, owner.y)

    assert {:ok, %{target_ref: ^current_target, aggressive: true, provoke_flag: ^provoker}} =
             Executor.execute(plant, @row)
  end

  test "a targeter beyond 14 cells of the owner is never picked" do
    {owner, plant} = plant_and_owner()
    attacker(owner, owner.x - 15, owner.y)
    assert {:ok, ^plant} = Executor.execute(plant, @row)

    edge = attacker(owner, owner.x + 14, owner.y + 14)
    assert {:ok, %{target_ref: ^edge}} = Executor.execute(plant, @row)
  end

  test "only the first 30 targeters in block order are candidates" do
    {owner, plant} = plant_and_owner()
    refs = for _ <- 1..31, do: attacker(owner, owner.x + 1, owner.y)

    # Newest first in this block. This seed picks slot 14 of 30, or slot 31 of 31.
    expected = Enum.at(refs, 17)
    :rand.seed(:exsss, {20, 2, 3})
    assert {:ok, %{target_ref: ^expected}} = Executor.execute(plant, @row)
  end

  test "with nothing targeting the owner the cast does nothing and does not fail" do
    {owner, plant} = plant_and_owner()
    self_casting = %{owner | casting: %{target: {:unit, {:player, owner.character_id}}}}
    :ok = UnitRegistry.update_unit_state(:player, owner.character_id, self_casting)
    assert {:ok, ^plant} = Executor.execute(plant, @row)
  end

  test "no master or an absent master leaves the caster unchanged" do
    caster = build(:mob_state, map_name: @map, target_ref: bystander(100, 100))
    orphan = %{caster | owner_player_id: System.unique_integer([:positive])}
    assert {:ok, ^caster} = Executor.execute(caster, @row)
    assert {:ok, ^orphan} = Executor.execute(orphan, @row)
  end

  defp plant_and_owner(modes \\ [:can_attack]) do
    owner = build(:player_state, map_name: @map)

    plant =
      build(:mob_state,
        mob_data: TestMob.definition(modes: modes),
        map_name: @map,
        x: owner.x - 14,
        y: owner.y,
        owner_player_id: owner.character_id,
        summon_kind: :flora,
        target_ref: bystander(owner.x - 15, owner.y)
      )

    publish({:player, owner.character_id}, owner)
    {owner, plant}
  end

  defp slave_of(master) do
    build(:mob_state,
      mob_data: TestMob.definition(modes: [:can_attack]),
      map_name: @map,
      master_id: master.instance_id,
      aggressive: true,
      target_ref: bystander(master.x - 1, master.y)
    )
  end

  defp bystander(x, y) do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        map_name: @map,
        x: x,
        y: y
      )

    ref = {:mob, mob.instance_id}
    publish(ref, mob)
    ref
  end

  defp attacker(owner, x, y) do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        map_name: @map,
        x: x,
        y: y,
        attack_target: {:player, owner.character_id}
      )

    ref = {:mob, mob.instance_id}
    publish(ref, mob)
    ref
  end

  defp publish({type, id}, state) do
    :ok = UnitRegistry.register_unit(type, id, state.__struct__, state, self())
    :ok = SpatialIndex.add_unit(type, id, state.x, state.y, state.map_name)
  end
end
