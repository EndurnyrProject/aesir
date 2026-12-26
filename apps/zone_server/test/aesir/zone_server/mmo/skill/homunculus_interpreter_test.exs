defmodule Aesir.ZoneServer.Mmo.Skill.HomunculusInterpreterTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.GroundSkill
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifAvoid
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifBrain
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifChange
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifHeal
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule MalformedCasterResultSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(_caster, _target, _level, _definition), do: {:ok, %{}}

    @impl true
    def validate(_caster, _target, _level, _definition), do: :ok
  end

  defmodule AutoCastProbeSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(caster, :self, 1, _definition) do
      send(self(), {:auto_cast_sp, caster.sp})
      {:ok, caster}
    end

    @impl true
    def validate(_caster, _target, _level, _definition), do: :ok
  end

  defmodule GroundCastProbeSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    def __skill_capabilities__, do: [:active]

    @impl true
    def cast(caster, {:ground, _x, _y}, 1, _definition), do: {:ok, caster}

    @impl true
    def validate(_caster, _target, _level, _definition), do: :ok
  end

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  setup do
    on_exit(&Catalog.reload/0)
    Catalog.reload()
    :ok
  end

  test "catalog discovers the production Lif kit with canonical definitions" do
    assert {:ok, %{id: 8_001, target_type: :self, item_cost: [%{id: 545, amount: 1}]}} =
             Catalog.by_name(:hlif_heal)

    assert {:ok, HlifHeal} = Catalog.active_module_for(:hlif_heal)
    assert {:ok, HlifAvoid} = Catalog.active_module_for(:hlif_avoid)
    assert {:ok, HlifChange} = Catalog.active_module_for(:hlif_change)
    assert :error = Catalog.active_module_for(:hlif_brain)

    assert HlifHeal.definition().sp_cost == [13, 16, 19, 22, 25]
    assert HlifHeal.definition(:renewal).cooldown == List.duplicate(20_000, 5)
    assert HlifHeal.definition(:pre_renewal).cooldown == List.duplicate(2_000, 5)
    assert HlifAvoid.definition().sp_cost == [20, 25, 30, 35, 40]
    assert HlifAvoid.definition().cooldown == List.duplicate(35_000, 5)
    assert HlifAvoid.definition().duration == [40_000, 35_000, 30_000, 25_000, 20_000]
    assert HlifBrain.definition().target_type == :passive
    assert HlifChange.definition().sp_cost == [100, 100, 100]
    assert HlifChange.definition().duration == [60_000, 180_000, 300_000]
    assert HlifChange.definition().cooldown == [600_000, 900_000, 1_200_000]
    assert {:ok, %{id: 8_005, name: :hami_castle}} = Catalog.by_id(8_005)
    assert :error = Catalog.by_id(8_017)
  end

  test "a cast holds every other skill: 200 ms, and in classic the skill's whole delay" do
    caster = homunculus(%{sp: 100, max_sp: 100, learned_skills: %{8_001 => 1, 8_002 => 1}})
    register_active(caster, owner())
    before = System.monotonic_time(:millisecond)

    assert {:instant, held, _effects} = Interpreter.begin_cast(caster, 8_002, 1, :self)

    delay = if GameMode.mode() == :renewal, do: 200, else: 35_000
    assert_in_delta held.act_delay_until, before + delay, 50
    assert_in_delta held.walk_delay_until, before + 1_300, 50
    assert {:error, :act_delayed} = Interpreter.begin_cast(held, 8_001, 1, :self)

    ready = %{held | act_delay_until: System.monotonic_time(:millisecond)}
    assert {:instant, _healed, _effects} = Interpreter.begin_cast(ready, 8_001, 1, :self)

    assert HomunculusState.release_skills(held).act_delay_until == held.walk_delay_until
  end

  test "auto-cast charges a Homunculus only two thirds SP and skips other requirements" do
    definition = %Definition{
      id: 9_999_901,
      name: :auto_cast_probe,
      display_name: "Auto Cast Probe",
      max_level: 1,
      target_type: :self,
      damage_type: :no_damage,
      requires: [:player_state, :inventory, :zeny],
      sp_cost: [12],
      zeny_cost: [100],
      item_cost: [%{id: 716, amount: 1}],
      require_ammo: [:arrow],
      ammo_qty: [1]
    }

    stub(Catalog, :by_id, fn
      9_999_901 -> {:ok, definition}
      other -> call_original(Catalog, :by_id, [other])
    end)

    stub(Catalog, :active_module_for, fn
      :auto_cast_probe -> {:ok, AutoCastProbeSkill}
      other -> call_original(Catalog, :active_module_for, [other])
    end)

    assert {:ok, updated} = Interpreter.auto_cast(homunculus(), definition.id, 1, :self)
    assert updated.sp == 92
    assert_received {:auto_cast_sp, 92}
  end

  test "a Homunculus ground cast broadcasts its world GID in an encodable packet" do
    definition = %Definition{
      id: 9_999_902,
      name: :ground_cast_probe,
      display_name: "Ground Cast Probe",
      max_level: 1,
      target_type: :ground,
      damage_type: :no_damage,
      requires: [:homunculus_state],
      sp_cost: [0]
    }

    stub(Catalog, :by_id, fn
      9_999_902 -> {:ok, definition}
      other -> call_original(Catalog, :by_id, [other])
    end)

    stub(Catalog, :active_module_for, fn
      :ground_cast_probe -> {:ok, GroundCastProbeSkill}
      other -> call_original(Catalog, :active_module_for, [other])
    end)

    caster = homunculus()

    expect(Broadcast, :to_in_range, fn "hom_cast_map", 12, 10, _range, packet ->
      assert %GroundSkill{src_id: src_id} = packet
      assert src_id == caster.world_gid
      refute src_id == caster.owner_character_id
      assert {:ok, _iodata, _size} = GroundSkill.encode(packet)
      :ok
    end)

    assert {:ok, _caster} =
             Interpreter.auto_cast(caster, definition.id, 1, {:ground, 12, 10})
  end

  test "Healing Touch returns the exact owner cost marker, its shown amount and owner-only heal" do
    caster = homunculus(%{level: 20, int: 5, learned_skills: %{8_001 => 5, 8_003 => 3}})
    caster = %{caster | combat_stats: %{caster.combat_stats | matk_min: 77, matk_max: 77}}
    register_active(caster, owner())

    assert {:instant, updated, effects} =
             Interpreter.begin_cast(caster, 8_001, 5, :self)

    assert updated.sp == 75
    assert updated.cooldowns[8_001] > System.monotonic_time(:millisecond)

    # Renewal: (20 + 5) / 5 * 30 * 5 / 10 = 75, +6% Brain Surgery = 79, + 77 MATK.
    # Pre-renewal: (20 + 5) / 8 * (4 + 5 * 8) = 132, +6% Brain Surgery = 139.
    healed = if GameMode.mode() == :renewal, do: 156, else: 139

    assert effects == [
             {:owner_item_cost, 545, 1},
             {:homunculus,
              {:show_effect, {:unit, {:player, 100}}, healed, HlifHeal.definition()}},
             {:player, {:apply_heal, healed, {:homunculus, caster.world_gid}}}
           ]
  end

  # unit.cpp:2176-2185, 2204-2205, status.cpp:2240-2247 and unit.cpp:2353-2363
  # (range 0 is nine cells for a non-player, skill.cpp:364): Healing Touch is
  # aimed at the owner, who must be registered, on the same map, not concealed
  # and within reach; every refusal is silent and spends nothing.
  describe "Healing Touch aimed at its owner" do
    test "refuses a missing owner, one on another map, a hidden one and one out of reach" do
      caster = homunculus(%{learned_skills: %{8_001 => 1}})

      assert {:error, :owner_not_found} = Interpreter.begin_cast(caster, 8_001, 1, :self)

      register_active(caster, %{owner() | map_name: "other_map"})
      assert {:error, :different_map} = Interpreter.begin_cast(caster, 8_001, 1, :self)

      register_active(caster, %{owner() | x: 20})
      assert {:error, :out_of_range} = Interpreter.begin_cast(caster, 8_001, 1, :self)

      register_active(caster, %{owner() | x: 11})
      assert {:instant, _updated, _effects} = Interpreter.begin_cast(caster, 8_001, 1, :self)

      register_active(caster, owner())
      :ok = StatusStorage.apply_status(:player, 100, :sc_hiding)
      assert {:error, :target_concealed} = Interpreter.begin_cast(caster, 8_001, 1, :self)
    end

    test "a dead owner is the effect's concern: SP and potion are spent, nothing healed" do
      caster = homunculus(%{learned_skills: %{8_001 => 1}})
      dead = %{owner() | action_state: :dead}
      dead = put_in(dead.stats.current_state.hp, 0)
      register_active(caster, dead)

      assert {:instant, updated, [{:owner_item_cost, 545, 1}]} =
               Interpreter.begin_cast(caster, 8_001, 1, :self)

      assert updated.sp == caster.sp - 13
    end
  end

  # The same owner row applies to the other two skills aimed at the master:
  # the owner must be registered, on the same map, not concealed and within
  # reach; every refusal is silent and spends nothing.
  describe "Urgent Escape and Defence aimed at their owner" do
    test "both refuse a missing owner, one on another map, a hidden one and one out of reach" do
      for {skill_id, class_id} <- [{8_002, 6_001}, {8_006, 6_002}] do
        reset_homunculus_world()
        caster = homunculus(%{class_id: class_id, name: "Hom", learned_skills: %{skill_id => 1}})

        assert {:error, :owner_not_found} = Interpreter.begin_cast(caster, skill_id, 1, :self)

        register_active(caster, %{owner() | map_name: "other_map"})
        assert {:error, :different_map} = Interpreter.begin_cast(caster, skill_id, 1, :self)

        register_active(caster, %{owner() | x: 20})
        assert {:error, :out_of_range} = Interpreter.begin_cast(caster, skill_id, 1, :self)

        register_active(caster, %{owner() | x: 11})
        assert {:instant, _updated, _effects} = Interpreter.begin_cast(caster, skill_id, 1, :self)

        register_active(caster, owner())
        :ok = StatusStorage.apply_status(:player, 100, :sc_hiding)
        assert {:error, :target_concealed} = Interpreter.begin_cast(caster, skill_id, 1, :self)
      end
    end
  end

  test "restricted begin rejects caster, species, rank, cooldown, passive, and target errors" do
    now = System.monotonic_time(:millisecond)
    caster = homunculus()

    for {updated, expected} <- [
          {%{caster | lifecycle: :dead, hp: 0, action_state: :dead}, :dead},
          {%{caster | action_state: :attacking}, :busy},
          {%{caster | class_id: 6_002}, :wrong_species},
          {%{caster | learned_skills: %{}}, :skill_not_learned},
          {%{caster | cooldowns: %{8_001 => now + 10_000}}, :on_cooldown}
        ] do
      assert {:error, ^expected} =
               Interpreter.begin_cast(updated, 8_001, 1, :self)
    end

    assert {:error, :skill_not_learned} =
             Interpreter.begin_cast(caster, 8_001, 2, :self)

    assert {:error, :passive_skill} =
             Interpreter.begin_cast(caster, 8_003, 1, :self)

    register_active(caster, owner())

    assert {:error, :invalid_target} =
             Interpreter.begin_cast(caster, 8_001, 1, {:unit, {:player, 100}})

    assert {:error, :unknown_skill} =
             Interpreter.begin_cast(caster, 8_017, 1, :self)
  end

  test "learned Mental Change remains castable after intimacy falls but requires evolved form" do
    original =
      homunculus(%{learned_skills: %{8_004 => 1}, sp: 101, max_sp: 101, intimacy_hundredths: 0})

    evolved = %{original | class_id: 6_009}
    register_active(evolved, owner())

    assert {:error, :skill_not_learned} =
             Interpreter.begin_cast(original, 8_004, 1, :self)

    assert {:error, :insufficient_sp} =
             Interpreter.begin_cast(%{evolved | sp: 100}, 8_004, 1, :self)

    assert {:instant, updated, effects} =
             Interpreter.begin_cast(evolved, 8_004, 1, :self)

    assert updated.sp == 1

    if GameMode.mode() == :renewal do
      assert effects == []
      assert StatusStorage.has_status?(:homunculus, evolved.world_gid, :sc_change)
    else
      assert List.last(effects) == {:homunculus, {:mental_change, evolved.world_gid, 1}}
    end
  end

  test "completion revalidates definition level and active kind" do
    caster = homunculus(%{action_state: :casting, learned_skills: %{8_001 => 99, 8_003 => 1}})

    assert {:error, :invalid_level} =
             Interpreter.complete_cast(caster, 8_001, 99, :self)

    assert {:error, :passive_skill} =
             Interpreter.complete_cast(caster, 8_003, 1, :self)
  end

  test "malformed caster results return the restricted-path fail-safe" do
    caster = homunculus(%{action_state: :casting})
    register_active(caster, owner())

    stub(Catalog, :active_module_for, fn :hlif_heal -> {:ok, MalformedCasterResultSkill} end)

    assert {:error, :invalid_caster_result} =
             Interpreter.complete_cast(caster, 8_001, 1, :self)
  end

  test "status gates remain mandatory after skill and target validation" do
    caster = homunculus()
    register_active(caster, owner())
    StatusStorage.apply_status(:homunculus, caster.world_gid, :sc_stun)

    assert {:error, :unknown_skill} =
             Interpreter.begin_cast(caster, 8_017, 1, :self)

    assert {:error, :passive_skill} =
             Interpreter.begin_cast(caster, 8_003, 1, :self)

    assert {:error, :wrong_species} =
             Interpreter.begin_cast(%{caster | class_id: 6_002}, 8_001, 1, :self)

    assert {:error, :invalid_target} =
             Interpreter.begin_cast(caster, 8_001, 1, {:unit, {:player, 100}})

    assert {:error, :status_blocked} =
             Interpreter.begin_cast(caster, 8_001, 1, :self)
  end

  test "Homunculus module validation follows status and cooldown checks but precedes SP" do
    caster = %{homunculus() | class_id: 6_002, learned_skills: %{8_005 => 1}}

    StatusStorage.apply_status(:homunculus, caster.world_gid, :sc_stun)

    assert {:error, :status_blocked} =
             Interpreter.begin_cast(caster, 8_005, 1, :self)

    StatusStorage.remove_status(:homunculus, caster.world_gid, :sc_stun)
    now = System.monotonic_time(:millisecond)

    assert {:error, :on_cooldown} =
             Interpreter.begin_cast(
               %{caster | cooldowns: %{8_005 => now + 10_000}},
               8_005,
               1,
               :self
             )

    assert {:error, :owner_not_found} =
             Interpreter.begin_cast(%{caster | sp: 0}, 8_005, 1, :self)
  end

  test "CastingHandler commits the refreshed homunculus on a failed attempt" do
    session = session()
    register_active(session.homunculus, session.game_state)
    original = session.homunculus
    refreshed = %{original | dex: 2}

    expect(Interpreter, :begin_cast, fn ^original, 8_002, 1, :self ->
      {:error, :invalid_target, refreshed}
    end)

    assert {:error, :invalid_target, committed} = CastingHandler.begin(session, 8_002, 1, :self)
    assert committed.homunculus.dex == 2
    assert committed.homunculus.sp == 100
    assert committed.homunculus.cooldowns == %{}
  end

  test "CastingHandler applies Avoid to exactly owner and Lif" do
    session = session()
    register_active(session.homunculus, session.game_state)

    assert {:ok, cast} = CastingHandler.begin(session, 8_002, 3, :self)
    assert cast.homunculus.sp == 70
    assert cast.homunculus.cooldowns[8_002] > System.monotonic_time(:millisecond)

    owner_status = StatusStorage.get_status(:player, 100, :sc_avoid)
    hom_status = StatusStorage.get_status(:homunculus, 1_500_001, :sc_avoid)
    assert owner_status.val1 == 3
    assert owner_status.val2 == 30
    assert hom_status.val1 == 3
    assert hom_status.val2 == 120
  end

  describe "a walking Homunculus" do
    test "stops on its cell and drops its target as its cast starts" do
      session = walking_session()
      register_active(session.homunculus, session.game_state)

      assert {:ok, cast} = CastingHandler.begin(session, 8_002, 3, :self)
      assert cast.homunculus.movement_state == :standing
      assert cast.homunculus.action_state == :idle
      assert cast.homunculus.target == nil
      assert {cast.homunculus.x, cast.homunculus.y} == {10, 10}
      assert cast.homunculus_runtime.movement_timer_ref == nil
      assert cast.homunculus_runtime.movement_path == []
      assert StatusStorage.get_status(:homunculus, 1_500_001, :sc_avoid)
    end

    test "stops and drops its target before insufficient SP prevents the effect" do
      session = walking_session()
      session = %{session | homunculus: %{session.homunculus | sp: 29}}
      register_active(session.homunculus, session.game_state)

      assert {:error, :insufficient_sp, failed} = CastingHandler.begin(session, 8_002, 3, :self)
      assert failed.homunculus.movement_state == :standing
      assert failed.homunculus.action_state == :idle
      assert failed.homunculus.target == nil
      assert failed.homunculus_runtime.movement_timer_ref == nil
      assert failed.homunculus_runtime.movement_path == []
      assert failed.homunculus.sp == 29
      assert failed.homunculus.cooldowns == %{}
      refute StatusStorage.has_status?(:homunculus, failed.homunculus.world_gid, :sc_avoid)
    end

    test "keeps walking when a cooldown refuses the cast before it starts" do
      session = walking_session()
      cooldowns = %{8_002 => System.monotonic_time(:millisecond) + 10_000}
      session = %{session | homunculus: %{session.homunculus | cooldowns: cooldowns}}
      register_active(session.homunculus, session.game_state)

      assert {:error, :on_cooldown, ^session} = CastingHandler.begin(session, 8_002, 3, :self)
    end
  end

  test "a timed cast can use SP recovered during the cast" do
    definition = %{HlifAvoid.definition() | cast_time: [1_000]}
    stub(Catalog, :by_id, fn 8_002 -> {:ok, definition} end)
    caster = homunculus(%{sp: 19})
    register_active(caster, owner())

    assert {:casting, started, _info} = Interpreter.begin_cast(caster, 8_002, 1, :self)
    casting = %{started | action_state: :casting}
    assert {:error, :insufficient_sp} = Interpreter.complete_cast(casting, 8_002, 1, :self)
    assert {:ok, paid} = Interpreter.complete_cast(%{casting | sp: 21}, 8_002, 1, :self)
    assert paid.sp == 1
  end

  test "cancel clears a lower-level timed-cast setup without settling resources" do
    token = make_ref()
    timer_ref = :erlang.start_timer(60_000, self(), :unused)
    casting = %{token: token, skill_id: 8_002, level: 1, target: :self}
    session = session()
    homunculus = %{session.homunculus | action_state: :casting, casting: casting}
    runtime = %{session.homunculus_runtime | cast_timer_ref: timer_ref}

    cancelled =
      CastingHandler.cancel(%{session | homunculus: homunculus, homunculus_runtime: runtime})

    assert cancelled.homunculus.sp == 100
    assert cancelled.homunculus.cooldowns == %{}
    assert cancelled.homunculus.action_state == :idle
    assert cancelled.homunculus.casting == nil
    assert cancelled.homunculus_runtime.cast_timer_ref == nil
  end

  defp reset_homunculus_world do
    UnitRegistry.unregister_unit(:player, 100)
    UnitRegistry.unregister_unit(:homunculus, 1_500_001)
    StatusStorage.remove_status(:player, 100, :sc_hiding)
  end

  defp walking_session do
    timer_ref = :erlang.start_timer(60_000, self(), :unused)
    on_exit(fn -> :erlang.cancel_timer(timer_ref) end)
    session = session()

    homunculus = %{
      session.homunculus
      | action_state: :moving,
        movement_state: :moving,
        target: {:mob, 9_001}
    }

    runtime = %{
      session.homunculus_runtime
      | movement_timer_ref: timer_ref,
        movement_path: [{11, 10}, {12, 10}]
    }

    %{session | homunculus: homunculus, homunculus_runtime: runtime}
  end

  defp session do
    %SessionState{game_state: owner(), connection_pid: self(), homunculus: homunculus()}
  end

  defp owner do
    %PlayerState{
      character_id: 100,
      map_name: "hom_cast_map",
      x: 10,
      y: 10,
      dir: 0,
      action_state: :idle,
      movement_state: :standing,
      inventory: %{},
      stats: %PlayerStats{
        base_stats: %BaseStats{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
        derived_stats: %DerivedStats{max_hp: 100, max_sp: 100, aspd: 150},
        combat_stats: %CombatStats{
          atk: 1,
          matk: 1,
          matk_min: 1,
          matk_max: 1,
          heal_matk_min: 1,
          heal_matk_max: 1,
          def: 1,
          mdef: 1,
          hit: 1,
          flee: 1,
          critical: 1
        },
        current_state: %CurrentState{hp: 50, sp: 100},
        progression: %PlayerProgression{
          base_level: 20,
          job_level: 20,
          learned_skills: %{}
        }
      }
    }
  end

  defp register_active(homunculus, player) do
    UnitRegistry.register_unit(
      :homunculus,
      homunculus.world_gid,
      HomunculusState,
      homunculus,
      self()
    )

    SpatialIndex.add_unit(
      :homunculus,
      homunculus.world_gid,
      homunculus.x,
      homunculus.y,
      homunculus.map_name
    )

    UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    SpatialIndex.add_unit(:player, player.character_id, player.x, player.y, player.map_name)
  end

  defp homunculus(overrides \\ %{}) do
    build(
      :homunculus_state,
      Map.merge(
        %{
          id: 1,
          owner_character_id: 100,
          owner_session_pid: self(),
          class_id: 6_001,
          name: "Lif",
          lifecycle: :active,
          level: 20,
          hp: 50,
          max_hp: 100,
          sp: 100,
          max_sp: 100,
          dex: 1,
          int: 1,
          learned_skills: %{8_001 => 1, 8_002 => 3, 8_003 => 1},
          world_gid: 1_500_001,
          map_name: "hom_cast_map",
          x: 10,
          y: 10,
          action_state: :idle,
          movement_state: :standing
        },
        overrides
      )
    )
  end
end
