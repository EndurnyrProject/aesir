defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.AmBerserkpitcherTest do
  use ExUnit.Case, async: false
  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.ItemManagement.ScriptCompiler
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmBerserkpitcher
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmPotionpitcher
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.ItemContainer
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @thrower 2_001
  @member 2_002
  @berserk_potion 657
  # Half of the 30 minutes the potion lasts when drunk.
  @thrown_duration 900_000

  # Other suites redefine the shared compiled item scripts with fixtures; the
  # throw reads the real potion script.
  setup_all do
    ScriptCompiler.compile_all!()
  end

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet, _opts ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(Broadcast, :to_player, fn _id, packet -> send(test_pid, {:to_player, packet}) end)
    stub(StatusSync, :send_stat_updates, fn _conn, _stats -> :ok end)
    stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)
    stub(InventoryOps, :apply_change, fn _id, _old, new, _change -> {:ok, new} end)
    :ok
  end

  describe "a completed cast" do
    @tag :capture_log
    test "costs 10 SP plus 8% of current SP and 2 potions, and speeds the recipient up for half as long" do
      thrower = register(player(@thrower, party_id: 7, base_level: 40))
      register(player(@member, party_id: 7, base_level: 85))

      after_cast = cast_end(thrower, @member)

      # 10 + 500 * 8 / 100 = 50
      assert after_cast.stats.current_state.sp == 450
      assert ItemContainer.held_amount(after_cast.inventory, @berserk_potion) == 1

      status = StatusStorage.get_status(:player, @member, :sc_aspdpotion2)
      assert {status.source_type, status.source_id} == {:player, @member}
      assert_in_delta status.expires_at - status.started_at, @thrown_duration, 50
      refute StatusStorage.has_status?(:player, @thrower, :sc_aspdpotion2)
      assert effects() == [{446, 1, @thrower, @member}]
    end

    @tag :capture_log
    test "fails on a player below the potion's level with the SP spent and the potions kept" do
      thrower = register(player(@thrower, party_id: 7, base_level: 99))
      register(player(@member, party_id: 7, base_level: 84))

      after_cast = cast_end(thrower, @member)

      assert after_cast.stats.current_state.sp == 450
      assert ItemContainer.held_amount(after_cast.inventory, @berserk_potion) == 3
      refute StatusStorage.has_status?(:player, @member, :sc_aspdpotion2)
      assert effects() == []
      assert_received {:to_player, %SkillCastFailed{skill_id: 446}}
    end

    test "is refused outside the party and guild, or without 2 potions, with nothing spent" do
      thrower = register(player(@thrower, party_id: 7, guild_id: 8, base_level: 99))
      register(player(@member, party_id: 9, guild_id: 10, base_level: 99))

      assert {:error, :invalid_target} =
               Interpreter.complete_cast(thrower, 446, 1, {:unit, @member})

      thrower = put_in(thrower.inventory[0].amount, 1)
      assert {:error, :missing_catalyst} = Interpreter.complete_cast(thrower, 446, 1, :self)
      refute StatusStorage.has_status?(:player, @thrower, :sc_aspdpotion2)
    end
  end

  test "the SP share truncates on its own before the flat 10 SP is added" do
    thrower = player(@thrower, [])
    thrower = put_in(thrower.stats.current_state.sp, 99)

    # 99 * 8 / 100 = 7
    assert %{sp: 17, sp_requirement: 17} =
             AmBerserkpitcher.dynamic_cost(thrower, :self, 1, AmBerserkpitcher.definition())
  end

  test "a summoned monster on the thrower's side takes it at any level, a wild one is refused" do
    thrower = register(player(@thrower, base_level: 40))
    own = register(build(:mob_state, instance_id: 3_001, owner_player_id: @thrower))
    wild = register(build(:mob_state, instance_id: 3_002))
    definition = AmBerserkpitcher.definition()

    for module <- [AmBerserkpitcher, AmPotionpitcher] do
      assert :ok = module.validate(thrower, {:unit, own.instance_id}, 1, definition)

      assert {:error, :invalid_target} =
               module.validate(thrower, {:unit, wild.instance_id}, 1, definition)
    end

    cast_end(thrower, own.instance_id)
    assert StatusStorage.has_status?(:mob, own.instance_id, :sc_aspdpotion2)
  end

  test "a throw at a skill unit shows itself and starts no status" do
    thrower = register(player(@thrower, base_level: 40))

    assert {:ok, ^thrower} =
             AmBerserkpitcher.cast_at_skill_unit(
               thrower,
               {:unit, 900_001},
               1,
               AmBerserkpitcher.definition()
             )

    assert effects() == [{446, 1, @thrower, 900_001}]
    refute StatusStorage.has_status?(:player, @thrower, :sc_aspdpotion2)
  end

  # Runs the cast end through the thrower's session handler, which settles and
  # delivers the throw. The cast bar, which only renewal has, is skipped, and the
  # recalculation is pinned so it cannot cap the SP at a low level's maximum.
  defp cast_end(thrower, target_id) do
    stub(Calculator, :calculate_stats, fn stats, _id, _equipped -> stats end)

    stub(Interpreter, :begin_cast, fn caster, 446, 1, target ->
      Interpreter.complete_cast(caster, 446, 1, target)
    end)

    state = %SessionState{connection_pid: self(), game_state: thrower}
    {:noreply, %{game_state: settled}} = SkillHandler.handle_use_skill(state, 446, 1, target_id)
    settled
  end

  defp player(id, opts) do
    state =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Pitcher#{id}",
        class: 18,
        sex: "M",
        last_map: "prontera",
        last_x: 150,
        last_y: 150,
        base_level: Keyword.get(opts, :base_level, 99),
        hp: 100,
        sp: 500
      })

    stats = Calculator.calculate_stats(state.stats, id, [])
    stats = %{stats | link_skills: %{446 => 1}}
    stats = put_in(stats.derived_stats.max_sp, 500)
    stats = put_in(stats.current_state.sp, 500)

    %{
      state
      | stats: stats,
        party_id: Keyword.get(opts, :party_id, 0),
        guild_id: Keyword.get(opts, :guild_id, 0),
        inventory: %{0 => %InventoryItem{nameid: @berserk_potion, amount: 3, equip: 0}},
        pending_inventory_persist: []
    }
  end

  defp register(%PlayerState{character_id: id} = player) do
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_unit(:player, id, player.x, player.y, player.map_name)
    player
  end

  defp register(%MobState{instance_id: id} = mob) do
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp effects do
    receive do
      {:packet, %SkillEffect{} = effect} ->
        [{effect.skill_id, effect.level, effect.src_id, effect.target_id} | effects()]

      {:packet, _other} ->
        effects()
    after
      0 -> []
    end
  end
end
