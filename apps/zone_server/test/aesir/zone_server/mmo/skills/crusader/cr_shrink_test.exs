defmodule Aesir.ZoneServer.Mmo.Skills.Crusader.CrShrinkTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory, only: [build: 2]

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrShrink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Autoguard
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Shrink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    :ok
  end

  setup :setup_ets_tables

  @skill_id 1002
  @shield_nameid 2101
  @left_hand 0x20

  describe "catalog" do
    @tag game_mode: :renewal
    test "resolves CR_SHRINK as a self-target quest toggle" do
      {:ok, definition} = Catalog.by_id(@skill_id)

      assert definition.max_level == 1
      assert definition.target_type == :self
      assert definition.sp_cost == [100]
      assert definition.quest_skill == true
      assert definition.quest_owner_job == :crusader
    end
  end

  describe "begin_attempt/4 shield gate" do
    test "a player with a shield equipped may cast" do
      assert {:ok, _caster} = CrShrink.begin_attempt(player_with_shield(), :self, 1, definition())
    end

    test "a player without a shield is refused" do
      assert {:error, :requires_shield} =
               CrShrink.begin_attempt(player_without_shield(), :self, 1, definition())
    end

    test "a mob caster skips the shield gate" do
      assert {:ok, _caster} = CrShrink.begin_attempt(build_mob(9001), :self, 1, definition())
    end
  end

  describe "cast/4 toggle" do
    test "casting applies the status" do
      caster = %PlayerState{character_id: 1000}

      expect(StatusInterpreter, :toggle_status, fn :player, 1000, :sc_shrink, params ->
        assert Keyword.fetch!(params, :val1) == 1
        {:ok, :applied}
      end)

      assert {:ok, ^caster} = CrShrink.cast(caster, :self, 1, definition())
    end

    test "re-casting toggles the status off" do
      caster = %PlayerState{character_id: 1000}

      expect(StatusInterpreter, :toggle_status, fn :player, 1000, :sc_shrink, _params ->
        {:ok, :removed}
      end)

      assert {:ok, ^caster} = CrShrink.cast(caster, :self, 1, definition())
    end

    test "a mob caster toggles on itself" do
      caster = build_mob(9002)

      expect(StatusInterpreter, :toggle_status, fn :mob, 9002, :sc_shrink, _params ->
        {:ok, :applied}
      end)

      assert {:ok, ^caster} = CrShrink.cast(caster, :self, 1, definition())
    end
  end

  describe "renewal Guard blocking with Shrink" do
    @describetag game_mode: :renewal

    setup do
      stats = %{progression: %{base_level: 10}, combat_stats: %CombatStats{}}
      guarder = build(:player_state, stats: stats)
      attacker = build(:player_state, stats: Map.put(stats, :base_stats, %{vit: 0}))

      guarder_id = guarder.character_id
      attacker_id = attacker.character_id
      :ok = UnitRegistry.register_player(guarder, self())
      :ok = UnitRegistry.register_player(attacker, self())
      :ok = StatusInterpreter.apply_status(:player, guarder_id, :sc_autoguard, val1: 10)
      :ok = StatusInterpreter.apply_status(:player, guarder_id, :sc_shrink, val1: 1)
      stub(SpecialEffect, :play, fn _unit, _effect, _target -> :ok end)
      seed_for_roll(1)

      %{guarder_id: guarder_id, attacker_id: attacker_id}
    end

    for {attack, hit, level, duration} <- [
          {"Bash Lv10", %{dmg_type: :physical, skill_id: 5, skill_level: 10}, 10, 5_000},
          {"Throw Stone Lv1",
           %{dmg_type: :misc, weapon_flag?: true, skill_id: 152, skill_level: 1}, 1, 20_500},
          {"a normal swing", %{dmg_type: :physical}, 0, 500}
        ] do
      test "stores a #{duration} ms stun after blocking #{attack}", context do
        %{guarder_id: guarder_id, attacker_id: attacker_id} = context
        hit = Map.put(unquote(Macro.escape(hit)), :attacker, {:player, attacker_id})
        stub(Resistance, :roll_rate, fn rate -> 5_000 <= rate end)

        before_ms = System.monotonic_time(:millisecond)
        assert {0, :miss} = StatusInterpreter.absorb_hit(:player, guarder_id, 40, hit)
        after_ms = System.monotonic_time(:millisecond)

        assert %{val1: unquote(level), source_id: ^guarder_id, expires_at: deadline} =
                 StatusStorage.get_status(:player, attacker_id, :sc_stun)

        assert deadline in (before_ms + unquote(duration))..(after_ms + unquote(duration))
      end
    end

    test "stores no stun when the roll is resisted", context do
      %{guarder_id: guarder_id, attacker_id: attacker_id} = context
      hit = %{dmg_type: :physical, attacker: {:player, attacker_id}, skill_id: 5, skill_level: 10}
      stub(Resistance, :roll_rate, fn rate -> 5_001 <= rate end)

      assert {0, :miss} = StatusInterpreter.absorb_hit(:player, guarder_id, 40, hit)
      refute StatusStorage.get_status(:player, attacker_id, :sc_stun)
    end
  end

  describe "maybe_stun_attacker/4 proc" do
    @tag game_mode: :pre_renewal
    test "classic pushes the attacker two cells away 5 percent per Guard level of the time" do
      :ok = StatusStorage.apply_status(:player, 3003, :sc_shrink, val1: 1)
      seed_for_roll(50)
      reject(&StatusInterpreter.apply_status/4)

      stub(TargetResolver, :resolve_target_position, fn {:player, 3003} ->
        {:ok, :player, {100, 100, "prontera"}}
      end)

      expect(Combat, :knockback, fn :mob, 7003, 100, 100, 2 -> :ok end)

      assert :ok = Shrink.maybe_stun_attacker({:player, 3003}, {:mob, 7003}, 10, {nil, nil})

      seed_for_roll(51)
      reject(&Combat.knockback/5)
      assert :ok = Shrink.maybe_stun_attacker({:player, 3003}, {:mob, 7003}, 10, {nil, nil})
    end

    @tag game_mode: :pre_renewal
    test "classic costs 15 SP" do
      {:ok, definition} = Catalog.by_id(1002)
      assert definition.sp_cost == [15]
    end

    test "does nothing when the guarder does not hold Shrink" do
      seed_for_roll(1)
      reject(&StatusInterpreter.apply_status/4)

      assert :ok = Shrink.maybe_stun_attacker({:player, 3002}, {:mob, 7002}, 10, {nil, nil})
    end
  end

  describe "Guard block integration" do
    @tag game_mode: :renewal
    test "a blocked hit stuns the attacker when the guarder also holds Shrink" do
      stub(SpecialEffect, :play, fn _unit, _effect, _target -> :ok end)
      :ok = StatusStorage.apply_status(:player, 4000, :sc_shrink, val1: 1)

      seed_for_roll(1)

      expect(StatusInterpreter, :apply_status, fn :mob, 7100, :sc_stun, _params -> :ok end)

      assert {:ok, 0, _entry} =
               Autoguard.absorb_damage(
                 {:player, 4000},
                 %StatusEntry{type: :sc_autoguard, val1: 10, state: %{block_chance: 30}},
                 %{damage: 40, dmg_type: :physical, attacker: {:mob, 7100}},
                 %{}
               )
    end

    test "a blocked hit without Shrink leaves the attacker unharmed" do
      stub(SpecialEffect, :play, fn _unit, _effect, _target -> :ok end)
      seed_for_roll(1)
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, 0, _entry} =
               Autoguard.absorb_damage(
                 {:player, 4001},
                 %StatusEntry{type: :sc_autoguard, val1: 10, state: %{block_chance: 30}},
                 %{damage: 40, dmg_type: :physical, attacker: {:mob, 7101}},
                 %{}
               )
    end
  end

  defp definition do
    {:ok, definition} = Catalog.by_id(@skill_id)
    definition
  end

  # Seeds `:rand` so the next `:rand.uniform(100)` returns exactly `target`.
  defp seed_for_roll(target) do
    seed =
      Enum.find(1..50_000, fn candidate ->
        :rand.seed(:exsss, {1, 1, candidate})
        :rand.uniform(100) == target
      end)

    :rand.seed(:exsss, {1, 1, seed})
  end

  defp player_with_shield do
    equipment =
      Stats.equipment_from_inventory([
        %InventoryItem{nameid: @shield_nameid, amount: 1, equip: @left_hand, identify: 1}
      ])

    %PlayerState{character_id: 1000, stats: %Stats{equipment: equipment}}
  end

  defp player_without_shield do
    %PlayerState{character_id: 1000, stats: %Stats{equipment: Stats.equipment_from_inventory([])}}
  end

  defp build_mob(instance_id) do
    mob_data = %MobDefinition{
      id: 1002,
      aegis_name: "test_mob",
      name: "Test Mob",
      level: 10,
      hp: 100,
      stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      attack_range: 1,
      size: :medium,
      race: :formless,
      element: {:neutral, 1},
      walk_speed: 200,
      attack_delay: 1_000,
      attack_motion: 500,
      client_attack_motion: 400,
      damage_motion: 300,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class([]),
      modes: []
    }

    spawn_ref = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5_000,
      spawn_area: %SpawnArea{x: 150, y: 150}
    }

    MobState.new(instance_id, mob_data, spawn_ref, "prontera", 150, 150)
  end
end
