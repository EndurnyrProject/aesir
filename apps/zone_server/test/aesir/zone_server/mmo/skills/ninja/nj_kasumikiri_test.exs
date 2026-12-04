defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKasumikiriTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjKasumikiri
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler, as: MobCombatHandler
  alias Aesir.ZoneServer.Unit.Mob.HitSkillEvents
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @caster_id 1_000
  @target_id 2_000
  @mob_caster_id 3_000
  @lv5_sp %{renewal: 8, pre_renewal: 18}

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})
    stub(ModifierCalculator, :get_battle_modifiers, fn _type, _id -> %{} end)
    stub(AttackValidator, :validate, fn _attacker, _target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, @target_id, _info -> :continue end)
    stub(StatusInterpreter, :absorb_hit, fn :mob, @target_id, damage, _info -> {damage, :hit} end)
    stub(StatusInterpreter, :after_damage_taken, fn :mob, @target_id, _info -> 0 end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
    stub(Coordinator, :mob_died, fn _map, _gid, _owner_id -> :ok end)
    :ok
  end

  test "a landed lv5 hit on a survivor hides the caster for 150 s in its own session and ends its Close Confine" do
    target({:neutral, 1}, 10_000)
    swing(:hit)
    caster = registered_ninja()
    :ok = StatusStorage.apply_status(:player, @caster_id, :sc_closeconfine)

    assert {:ok, cast} = Interpreter.complete_cast(caster, 528, 5, {:unit, @target_id})
    refute StatusStorage.has_status?(:player, @caster_id, :sc_hiding)

    assert_received {:skill, {:deferred, NjKasumikiri, notice}}
    assert :ok = NjKasumikiri.deferred(notice, cast)
    assert %{val1: 5, val2: 150} = StatusStorage.get_status(:player, @caster_id, :sc_hiding)
    refute StatusStorage.has_status?(:player, @caster_id, :sc_closeconfine)
  end

  test "a survival notice reaching a caster that warped since the cast gives no Hiding" do
    target({:neutral, 1}, 10_000)
    swing(:hit)

    assert {:ok, cast} =
             Interpreter.complete_cast(registered_ninja(), 528, 5, {:unit, @target_id})

    assert_received {:skill, {:deferred, NjKasumikiri, notice}}

    for warped <- [
          PlayerState.relocate(cast, "payon", 50, 50),
          PlayerState.relocate(cast, "prontera", 30, 30)
        ] do
      assert :ok = NjKasumikiri.deferred(notice, warped)
      refute StatusStorage.has_status?(:player, @caster_id, :sc_hiding)
    end
  end

  test "a Coma hit notifies the caster after the Coma settles HP and SP and before the mob's hit reactions" do
    live = target({:neutral, 1}, 10_000)
    swing(:hit)
    stub(EquipComa, :trigger?, fn _attacker, _target -> true end)

    stub(MobSession, :apply_coma, fn _pid, source, metadata ->
      {:noreply, _mob} = MobCombatHandler.handle_coma(source, metadata, %{live | sp: 50})
      :ok
    end)

    stub(HitSkillEvents, :run, fn mob, damage, _attacker, _metadata, _tick ->
      send(self(), {:hit_reaction, damage, mob.sp})
      mob
    end)

    assert {:ok, _cast} =
             Interpreter.complete_cast(registered_ninja(), 528, 5, {:unit, @target_id})

    {:messages, messages} = Process.info(self(), :messages)

    assert [{:skill, {:deferred, NjKasumikiri, _notice}}, {:hit_reaction, 9_999, 1}] =
             Enum.filter(messages, &(elem(&1, 0) in [:skill, :hit_reaction]))
  end

  test "a missed or killing hit pays its SP and gives no Hiding" do
    for {swing, hp} <- [miss: 10_000, hit: 1] do
      target({:neutral, 1}, hp)
      swing(swing)
      caster = registered_ninja()

      assert {:ok, cast} = Interpreter.complete_cast(caster, 528, 5, {:unit, @target_id})

      assert cast.stats.current_state.sp ==
               caster.stats.current_state.sp - @lv5_sp[GameMode.mode()]

      refute_received {:skill, {:deferred, NjKasumikiri, _notice}}
      refute StatusStorage.has_status?(:player, @caster_id, :sc_hiding)
    end
  end

  test "a hit that kills a target its snapshot still shows healthy gives no Hiding" do
    target({:neutral, 1}, 10_000, 1)
    swing(:hit)

    assert {:ok, _caster} =
             Interpreter.complete_cast(registered_ninja(), 528, 5, {:unit, @target_id})

    assert_received {:damage, damage} when damage > 0
    refute_received {:skill, {:deferred, NjKasumikiri, _notice}}
    refute StatusStorage.has_status?(:player, @caster_id, :sc_hiding)
  end

  describe "renewal" do
    @describetag game_mode: :renewal

    test "a lv5 hit strikes for 200 percent" do
      target({:neutral, 1}, 10_000)
      swing(:hit)

      mob =
        caster_mob(
          atk: 0,
          atk2: 0,
          level: 30,
          stats: %{str: 20, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}
        )

      assert {:ok, _mob} =
               NjKasumikiri.cast(mob, {:unit, @target_id}, 5, NjKasumikiri.definition())

      assert_received {:damage, 100}
    end
  end

  describe "pre-renewal" do
    @describetag game_mode: :pre_renewal

    test "a lv5 hit strikes for 150 percent" do
      target({:neutral, 1}, 10_000)
      swing(:hit)
      mob = caster_mob(atk: 80, atk2: 80)

      assert {:ok, _mob} =
               NjKasumikiri.cast(mob, {:unit, @target_id}, 5, NjKasumikiri.definition())

      assert_received {:damage, 120}
    end
  end

  test "a connected hit the target's element turns into 0 damage gives no Hiding" do
    target({:ghost, 4}, 10_000)
    swing(:hit)

    assert {:ok, _caster} =
             Interpreter.complete_cast(registered_ninja(), 528, 5, {:unit, @target_id})

    refute_received {:skill, {:deferred, NjKasumikiri, _notice}}
    refute StatusStorage.has_status?(:player, @caster_id, :sc_hiding)
  end

  defp swing(result),
    do: stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> result end)

  defp registered_ninja do
    caster = ninja()
    :ok = UnitRegistry.register_unit(:player, @caster_id, PlayerState, caster, self())
    caster
  end

  defp ninja do
    %{stats: stats} =
      state =
      PlayerState.new(
        Aesir.Factory.build(:character,
          id: @caster_id,
          account_id: @caster_id,
          class: 25,
          base_level: 50,
          last_map: "prontera",
          last_x: 10,
          last_y: 10,
          hp: 100,
          sp: 100
        )
      )

    %{state | stats: %{stats | progression: %{stats.progression | learned_skills: %{528 => 5}}}}
  end

  defp caster_mob(definition) do
    build(:mob_state,
      instance_id: @mob_caster_id,
      mob_data: TestMob.definition(definition),
      x: 10,
      y: 10
    )
    |> TestMob.publish()
  end

  # The resolver sees the published snapshot at `hp`; the delivered hit settles
  # in the mob's own damage handler against its live HP.
  defp target(element, hp, live_hp \\ nil) do
    stats = %{str: 10, agi: 10, vit: 0, int: 5, dex: 10, luk: 5}

    mob =
      build(:mob_state,
        instance_id: @target_id,
        mob_data: TestMob.definition(element: element, hp: 10_000, stats: stats),
        hp: hp,
        x: 11,
        y: 10
      )
      |> TestMob.publish()

    live = %{mob | hp: live_hp || hp}

    stub(MobSession, :apply_damage, fn _pid, damage, attacker, metadata ->
      send(self(), {:damage, damage})
      {:noreply, _mob} = MobCombatHandler.handle_apply_damage(damage, attacker, metadata, live)
      :ok
    end)

    stub(TargetResolver, :resolve, fn _target -> {:ok, self(), mob, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn _state, :mob -> :ok end)
    stub(Combat, :resolve_target_position, fn _target -> {:ok, :mob, {11, 10, "prontera"}} end)
    live
  end
end
