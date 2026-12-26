defmodule Aesir.ZoneServer.Unit.Player.Handlers.HealthHandlerTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory, only: [build: 2]

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.CastCancel
  alias Aesir.Net.DamageDealt
  alias Aesir.Net.ItemRemoved
  alias Aesir.Net.ParamChange
  alias Aesir.Net.RespawnResult
  alias Aesir.Net.Resurrect
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Berserk
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Lifecycle.Event
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.MountHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillTextInputHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Timing
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Phoenix.PubSub

  # SP_HP param id / SP_BASE_EXP / SP_JOB_EXP
  @sp_hp 5
  @sp_base_exp 1
  @sp_job_exp 2

  defmodule FiniteDeathSurvivor do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_health_death_survivor,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff],
      remove_on_death: false
  end

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(StatusInterpreter, :on_damage, fn _, _, _ -> :ok end)
    stub(UnitRegistry, :update_unit_state, fn _, _, _ -> :ok end)

    stub(UnitRegistry, :get_unit_info, fn :player, 1 ->
      {:ok, %{stats: %{max_hp: 100, max_sp: 50, current_hp: 0, current_sp: 10}}}
    end)

    stub(ModifierCalculator, :get_all_modifiers, fn :player, _ -> %{} end)
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
    stub(CharacterPersistence, :update_character, fn _, _, _ -> {:ok, %Character{}} end)
    stub(SpatialIndex, :remove_player, fn _ -> :ok end)
    stub(SpatialIndex, :clear_visibility, fn _ -> :ok end)
    stub(SpatialIndex, :add_player, fn _, _, _, _ -> :ok end)
    stub(MovementHandler, :handle_visibility_update, fn game_state -> game_state end)

    :ok = MapFlags.set_runtime("prontera", :noexppenalty, false)
    :ok = MapFlags.set_runtime("prontera", :nozenypenalty, false)

    :ok
  end

  describe "damaged_hp/2" do
    test "subtracts damage and clamps at 0" do
      assert HealthHandler.damaged_hp(100, 30) == 70
      assert HealthHandler.damaged_hp(20, 50) == 0
    end
  end

  describe "standing on damage" do
    test "sourced HP damage stands the player, ends Tension Relax and resets sitting recovery" do
      timing = %Timing{sitting_hp_acc: 900, sitting_sp_acc: 400, skill_hp_acc: 300}
      state = %{build_state(100, :sitting) | regen_timing: timing}
      :ok = StatusStorage.apply_status(:player, 1, :sc_tensionrelax, val1: 1)

      expect(Broadcast, :to_in_range, fn "prontera",
                                         50,
                                         50,
                                         _,
                                         %DamageDealt{src_id: 1, type: 3} ->
        :ok
      end)

      assert {:noreply, hit} = HealthHandler.apply_damage(30, {:mob, 2}, state)
      assert hit.game_state.action_state == :idle
      assert hit.game_state.stats.current_state.hp == 70
      assert hit.regen_timing == %{timing | sitting_hp_acc: 0, sitting_sp_acc: 0}
      refute StatusStorage.has_status?(:player, 1, :sc_tensionrelax)
    end

    test "a lethal hit broadcasts the stand before death" do
      stub(Broadcast, :to_in_range, fn _, _, _, _, packet -> send(self(), packet) end)

      assert {:noreply, dead} =
               HealthHandler.apply_damage(100, {:mob, 2}, build_state(100, :sitting))

      assert dead.game_state.action_state == :dead
      assert_received %DamageDealt{src_id: 1, type: 3}
    end

    test "zero damage and sourceless HP loss leave the player seated" do
      state = build_state(100, :sitting)
      assert {:noreply, blocked} = HealthHandler.apply_damage(0, {:mob, 2}, state)
      assert blocked.game_state.action_state == :sitting
      assert {:noreply, drained} = HealthHandler.apply_damage(10, nil, blocked)
      assert drained.game_state.action_state == :sitting
    end

    test "coma uses the hit amount, not the HP lost to the one-HP floor" do
      assert {:noreply, missed} =
               HealthHandler.apply_coma({:mob, 2}, %{hit_damage: 0}, build_state(100, :sitting))

      assert missed.game_state.action_state == :sitting

      assert {:noreply, hit} =
               HealthHandler.apply_coma({:mob, 2}, %{hit_damage: 10}, build_state(1, :sitting))

      assert hit.game_state.action_state == :idle
    end
  end

  describe "apply_damage/3" do
    test "publishes the complete party-visible resource snapshot" do
      state = build_state(100, :idle)
      game_state = %{state.game_state | party_id: 7, character_name: "Aesir"}

      expect(Manager, :sync_member, fn 7, 1, member ->
        assert member == %Member{
                 char_id: 1,
                 account_id: 100,
                 name: "Aesir",
                 job_id: 0,
                 base_level: 1,
                 hp: 70,
                 max_hp: 100,
                 sp: 10,
                 max_sp: 50,
                 ap: 0,
                 max_ap: 0,
                 online: true,
                 map_name: "prontera"
               }

        {:ok, %{}}
      end)

      assert {:noreply, %{game_state: %{stats: %{current_state: %{hp: 70}}}}} =
               HealthHandler.apply_damage(30, 2001, %{state | game_state: game_state})
    end

    test "reduces HP and pushes an SP_HP update when the player survives" do
      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(30, 2001, build_state(100, :idle))

      assert game_state.stats.current_state.hp == 70
      assert game_state.action_state == :idle
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: 70}}}
    end

    test "invokes status on_damage with post-damage HP populated" do
      test_pid = self()

      stub(StatusInterpreter, :on_damage, fn :player, char_id, damage_info ->
        send(test_pid, {:on_damage_called, char_id, damage_info})
        :ok
      end)

      HealthHandler.apply_damage(30, 2001, build_state(100, :idle))

      assert_received {:on_damage_called, 1, damage_info}
      assert damage_info.damage == 30
      assert damage_info.hp_after == 70
      assert damage_info.max_hp == 100
    end

    test "kills the player and marks them dead when HP reaches 0" do
      :ok = Lifecycle.subscribe()

      timing = %Timing{
        clock_ms: 6_000,
        hp_last_ms: 4_000,
        skill_hp_acc: 5_000,
        skill_sp_acc: 5_000,
        sitting_hp_acc: 5_000,
        sitting_sp_acc: 5_000
      }

      state = %{build_state(100, :idle) | regen_timing: timing}

      {:noreply, %{game_state: game_state} = dead} = HealthHandler.apply_damage(150, 2001, state)

      assert dead.regen_timing == Timing.initial()
      assert DieCounter.count(game_state) == 1
      assert game_state.stats.current_state.hp == 0
      assert game_state.action_state == :dead
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: 0}}}

      assert_receive {:unit_lifecycle,
                      %Event{
                        unit_type: :player,
                        unit_id: 1,
                        reason: :death,
                        old_map: "prontera",
                        new_map: nil
                      } = event}

      refute_receive {:unit_lifecycle, ^event}
    end

    test "a committed zero-HP state from a skill cost dies without an attacker, others pass" do
      :ok = Lifecycle.subscribe()
      alive = build_state(100, :idle)

      assert {:noreply, ^alive} = HealthHandler.settle_lethal_cost(alive)
      refute_receive {:unit_lifecycle, %Event{reason: :death}}

      drained = put_in(alive.game_state.stats.current_state.hp, 0)
      {:noreply, %{game_state: game_state}} = HealthHandler.settle_lethal_cost(drained)

      assert game_state.action_state == :dead
      assert_receive {:unit_lifecycle, %Event{unit_type: :player, unit_id: 1, reason: :death}}

      dead = %{drained | game_state: game_state}
      assert {:noreply, ^dead} = HealthHandler.settle_lethal_cost(dead)
    end

    test "normalizes a legacy integer attacker id to a typed player ref for death" do
      previous_level = :logger.get_primary_config().level
      :ok = :logger.set_primary_config(:level, :info)

      log =
        try do
          ExUnit.CaptureLog.capture_log(fn ->
            HealthHandler.apply_damage(150, 2001, build_state(100, :idle))
          end)
        after
          :logger.set_primary_config(:level, previous_level)
        end

      assert log =~ "killed by {:player, 2001}"
    end

    test "death clears the pending skill text timer and a stale timeout preserves a later prompt" do
      timer_ref = Process.send_after(self(), {:skill_text_input_timeout, 41}, 60_000)

      pending = %SessionState.PendingSkillTextInput{
        request_id: 41,
        skill_id: 9_001,
        level: 1,
        target: {:ground, 51, 50},
        timer_ref: timer_ref
      }

      initial = %{build_state(100, :idle) | pending_skill_text_input: pending}
      assert {:noreply, dead} = HealthHandler.apply_damage(100, 2001, initial)
      assert dead.pending_skill_text_input == nil
      assert Process.read_timer(timer_ref) == false

      later_timer = Process.send_after(self(), :later_timeout, 60_000)
      later_pending = %{pending | request_id: 42, timer_ref: later_timer}
      later = %{dead | pending_skill_text_input: later_pending}

      assert {:noreply, preserved} = SkillTextInputHandler.handle_timeout(later, 41)
      assert preserved.pending_skill_text_input == later_pending
      assert is_integer(Process.read_timer(later_timer))
      SkillTextInputHandler.clear(preserved)
    end

    test "death filters statuses and recalculates once after the batch" do
      test_pid = self()
      :ok = PubSub.subscribe(Aesir.PubSub, "player:1")
      Registry.register_module(FiniteDeathSurvivor)
      :ok = StatusStorage.apply_status(:player, 1, :sc_steelbody)

      :ok =
        StatusStorage.apply_status(:player, 1, :sc_test_health_death_survivor, duration: 60_000)

      assert StatusStorage.has_status?(:player, 1, :sc_steelbody)

      expect(StatusManager, :recalculate_after_status_change, fn state ->
        send(test_pid, :synchronous_status_refresh)
        call_original(StatusManager, :recalculate_after_status_change, [state])
      end)

      assert {:noreply, _} =
               HealthHandler.apply_damage(100, 2001, build_recalculable_state(100, :idle))

      refute StatusStorage.has_status?(:player, 1, :sc_steelbody)

      assert %{expires_at: expires_at} =
               StatusStorage.get_status(:player, 1, :sc_test_health_death_survivor)

      assert is_integer(expires_at)
      assert_received :synchronous_status_refresh
      refute_received :synchronous_status_refresh
      refute_received {:stats, :status_changed}
    end

    test "death does not dismount: SC_RIDING and the option bit both survive status cleanup" do
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_riding) end)

      riding_bit = Option.id(:riding)
      :ok = StatusStorage.apply_status(:player, 1, :sc_riding, val1: 3)
      assert StatusStorage.has_status?(:player, 1, :sc_riding)

      state = put_in(build_recalculable_state(100, :idle).game_state.option, riding_bit)

      assert {:noreply, %{game_state: game_state} = new_state} =
               HealthHandler.apply_damage(100, 2001, state)

      assert game_state.action_state == :dead
      assert game_state.option == riding_bit
      assert MountHandler.riding?(new_state)
      assert StatusStorage.has_status?(:player, 1, :sc_riding)
      assert StatusStorage.get_status(:player, 1, :sc_riding).val1 == 3
    end

    test "death does not unload the cart: SC_PUSHCART survives status cleanup" do
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_push_cart) end)

      :ok = StatusStorage.apply_status(:player, 1, :sc_push_cart, val1: 5, val2: 1)
      assert StatusStorage.has_status?(:player, 1, :sc_push_cart)

      state = put_in(build_recalculable_state(100, :idle).game_state.cart_type, 1)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_damage(100, 2001, state)

      assert game_state.action_state == :dead
      assert game_state.cart_type == 1
      assert StatusStorage.has_status?(:player, 1, :sc_push_cart)
      assert StatusStorage.get_status(:player, 1, :sc_push_cart).val1 == 5
    end

    test "death clears spirit spheres and cancels their expiry timer" do
      now = System.monotonic_time(:millisecond)
      {spheres, _sphere} = SpiritSpheres.new() |> SpiritSpheres.summon(now + 60_000, 5)
      timer_ref = Process.send_after(self(), :spirit_sphere_timer, 60_000)

      state = build_state(100, :idle)

      state = %{
        state
        | game_state: %{
            state.game_state
            | spirit_spheres: spheres,
              spirit_sphere_timer: timer_ref,
              spirit_sphere_timer_generation: 4,
              spirit_sphere_revision: 3
          }
      }

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_damage(100, 2001, state)

      assert SpiritSpheres.count(game_state.spirit_spheres) == 0
      assert game_state.spirit_sphere_timer == nil
      assert game_state.spirit_sphere_timer_generation == 5
      assert game_state.spirit_sphere_revision == 4
      assert Process.cancel_timer(timer_ref) == false

      assert_receive {:send, :world,
                      {:spirit_sphere_update, %{count: 0, revision: 4, unit_id: 1}}}
    end

    test "retains the corpse position and visibility relationship after broadcasting death" do
      visible_players = MapSet.new([2])
      state = build_state(100, :idle)
      state = put_in(state.game_state.visible_players, visible_players)

      reject(&SpatialIndex.remove_player/1)
      reject(&SpatialIndex.clear_visibility/1)

      expect(Broadcast, :to_visible_players, fn dead_state,
                                                %UnitDespawn{
                                                  gid: 1,
                                                  reason: reason
                                                } ->
        assert dead_state.action_state == :dead
        assert dead_state.visible_players == visible_players
        assert reason == DespawnReason.died()
        :ok
      end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_damage(150, 2_001, state)

      assert {game_state.x, game_state.y, game_state.map_name} == {50, 50, "prontera"}
      assert game_state.visible_players == visible_players
    end

    test "lethal damage cancels the active cast and action without moving the player" do
      state = casting_state(60_000)
      timer_ref = state.game_state.casting.timer_ref

      assert is_integer(Process.read_timer(timer_ref))

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_damage(150, 2_001, state)

      assert game_state.stats.current_state.hp == 0
      assert game_state.action_state == :dead
      assert game_state.casting == nil
      assert game_state.state_context == %{}
      assert {game_state.x, game_state.y, game_state.map_name} == {50, 50, "prontera"}
      assert Process.read_timer(timer_ref) == false
    end

    test "lethal damage stops an active walk at the death coordinate" do
      state = build_state(100, :idle)
      {:ok, moving} = PlayerState.transition_to(state.game_state, :moving)
      moving = PlayerState.set_path(moving, [{51, 50}, {52, 50}])

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_damage(150, 2_001, %{state | game_state: moving})

      assert game_state.action_state == :dead
      assert game_state.movement_state == :standing
      assert game_state.walk_path == []
      assert {game_state.x, game_state.y} == {50, 50}
    end

    test "lethal damage cancels the active combat action and timer" do
      state = build_state(100, :idle)
      {:ok, attacking} = PlayerState.transition_to(state.game_state, :attacking)
      timer_ref = Process.send_after(self(), :attack_tick, 60_000)

      attacking =
        attacking
        |> PlayerState.set_combat_intent(2_001, 0)
        |> PlayerState.set_continuous_timer(timer_ref)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_damage(150, 2_001, %{state | game_state: attacking})

      assert game_state.action_state == :dead
      assert game_state.combat_target_id == nil
      assert game_state.continuous_attack_timer == nil
      assert Process.read_timer(timer_ref) == false
    end

    test "clears a pending skill menu on death" do
      state = %{
        build_state(100, :idle)
        | pending_skill_menu: %{
            skill_id: 380,
            kind: :SKILLS,
            entry_ids: [11],
            level: 1
          }
      }

      assert {:noreply, new_state} = HealthHandler.apply_damage(150, 2001, state)
      assert new_state.pending_skill_menu == nil
    end

    test "ignores damage on an already dead player" do
      state = build_state(0, :dead)

      assert {:noreply, ^state} = HealthHandler.apply_damage(50, 2001, state)
      refute_received {:send_packet, _}
    end

    test "ignores non-positive damage" do
      state = build_state(100, :idle)

      assert {:noreply, ^state} = HealthHandler.apply_damage(0, 2001, state)
    end

    test "interrupts a survivable cast in the variable phase" do
      test_pid = self()
      stub(Broadcast, :to_player, fn 1, packet -> send(test_pid, {:to_player, packet}) end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet, _opts -> :ok end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(30, 2001, casting_state(-100))

      assert game_state.action_state == :idle
      assert_received {:to_player, %CastCancel{gid: 1}}
    end

    test "interrupts a survivable cast in the fixed phase too" do
      test_pid = self()
      stub(Broadcast, :to_player, fn 1, packet -> send(test_pid, {:to_player, packet}) end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet, _opts -> :ok end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(30, 2001, casting_state(60_000))

      assert game_state.action_state == :idle
      assert_received {:to_player, %CastCancel{gid: 1}}
    end
  end

  describe "when-hit equipment procs" do
    alias Aesir.ZoneServer.Mmo.Combat.BattleFlags

    @when_hit_heal %{
      {:auto_cast, :when_hit} => [
        %{
          skill_id: 28,
          level: 1,
          rate: 1_000,
          flag: BattleFlags.fill_battle(0),
          force: 0,
          card_id: 0
        }
      ]
    }

    defp proc_event(overrides \\ []) do
      Map.merge(
        %{
          attack_flag: BattleFlags.build(:weapon, :short, false),
          divisions: 1,
          hit_class: :hit,
          damage: 10,
          attack_effects?: true,
          counter_effects?: true,
          arrow_attack?: false,
          skill_id: nil
        },
        Map.new(overrides)
      )
    end

    defp wearing_state(hp) do
      put_in(
        build_state(hp, :idle).game_state.stats.modifiers.equipment,
        @when_hit_heal
      )
    end

    setup do
      test_pid = self()
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, test_pid} end)
      stub(CharacterPersistence, :update_stats, fn _id, _fields, _opts -> {:ok, %Character{}} end)
      :ok
    end

    test "a surviving recipient runs its when-hit procs after the HP change" do
      HealthHandler.apply_damage(10, {:mob, 7}, %{proc_event: proc_event()}, wearing_state(100))

      assert_received {:"$gen_cast", {:skill, {:equip_proc, %{branch: :counter, skill_id: 28}}}}
    end

    test "a devotee spared an immediate hit by Devotion still reaches its counter stage" do
      HealthHandler.apply_damage(
        0,
        {:mob, 7},
        %{proc_event: proc_event(damage: 40)},
        wearing_state(100)
      )

      assert_received {:"$gen_cast", {:skill, {:equip_proc, %{branch: :counter}}}}
    end

    test "a lethal hit or a hit without an event runs no when-hit proc" do
      HealthHandler.apply_damage(100, {:mob, 7}, %{proc_event: proc_event()}, wearing_state(100))
      HealthHandler.apply_damage(10, {:mob, 7}, %{}, wearing_state(100))

      refute_received {:"$gen_cast", {:skill, {:equip_proc, _}}}
    end

    test "a coma hit leaves the recipient alive and runs its when-hit procs" do
      HealthHandler.apply_coma({:mob, 7}, %{proc_event: proc_event()}, wearing_state(100))

      assert_received {:"$gen_cast", {:skill, {:equip_proc, %{branch: :counter}}}}
    end
  end

  describe "survival notice" do
    setup do
      stub(CharacterPersistence, :update_stats, fn _id, _fields, _opts -> {:ok, %Character{}} end)
      :ok
    end

    test "reaches the attacker for a hit or a coma the player lives through, never a lethal one" do
      notice = %{notify_on_survive: {self(), __MODULE__, :rider}}

      HealthHandler.apply_damage(10, {:mob, 7}, notice, build_state(100, :idle))
      assert_received {:skill, {:deferred, __MODULE__, :rider}}

      HealthHandler.apply_coma({:mob, 7}, notice, build_state(100, :idle))
      assert_received {:skill, {:deferred, __MODULE__, :rider}}

      HealthHandler.apply_damage(100, {:mob, 7}, notice, build_state(100, :idle))
      refute_received {:skill, {:deferred, __MODULE__, :rider}}
    end
  end

  describe "logout window" do
    test "HP damage from a source opens it" do
      assert {:noreply, hit} =
               HealthHandler.apply_damage(30, {:mob, 2}, %{}, build_state(100, :idle))

      assert is_integer(hit.canlog_at)
    end

    test "no HP damage or no source leaves it closed" do
      stub(Broadcast, :to_in_range, fn _, _, _, _, _, _ -> :ok end)

      assert {:noreply, %{canlog_at: nil}} =
               HealthHandler.apply_damage(0, {:mob, 2}, %{}, build_state(100, :idle))

      assert {:noreply, %{canlog_at: nil}} =
               HealthHandler.apply_damage(30, nil, %{status_tick?: true}, build_state(100, :idle))
    end

    test "a coma opens it only when the hit dealt damage" do
      assert {:noreply, missed} =
               HealthHandler.apply_coma({:mob, 2}, %{hit_damage: 0}, build_state(100, :idle))

      assert missed.canlog_at == nil

      assert {:noreply, hit} =
               HealthHandler.apply_coma({:mob, 2}, %{hit_damage: 40}, build_state(1, :idle))

      assert is_integer(hit.canlog_at)
    end

    test "death leaves it open for the same millisecond only" do
      assert {:noreply, dead} =
               HealthHandler.apply_damage(150, {:mob, 2}, %{}, build_state(100, :idle))

      assert dead.game_state.action_state == :dead
      assert dead.canlog_at <= System.monotonic_time(:millisecond) - 10_000
    end
  end

  describe "apply_coma/2" do
    test "leaves a living player at 1 HP and 1 SP through damage and sync paths" do
      test_pid = self()

      expect(StatusInterpreter, :on_damage, fn :player, 1, damage_info ->
        send(test_pid, {:coma_damage, damage_info})
        :ok
      end)

      stub(CharacterPersistence, :update_stats, fn id, fields, opts ->
        send(test_pid, {:coma_persist, id, fields, opts})
        {:ok, %Character{}}
      end)

      assert {:noreply, %{game_state: %{stats: %{current_state: current}}}} =
               HealthHandler.apply_coma({:player, 2}, build_state(20, :idle))

      assert current.hp == 1
      assert current.sp == 1
      assert_received {:coma_damage, %{damage: 19, hp_after: 1, max_hp: 100}}
      assert_received {:coma_persist, 1, %{hp: 1}, [async: true]}
      assert_received {:coma_persist, 1, %{sp: 1}, [async: true]}

      hp_id = StatusParams.hp()
      sp_id = StatusParams.sp()
      assert_received {:send, _, {_, %ParamChange{var_id: ^hp_id, value: 1}}}
      assert_received {:send, _, {_, %ParamChange{var_id: ^sp_id, value: 1}}}
    end

    test "is idempotent once HP and SP are already 1, still notifying statuses of the hit" do
      state = put_in(build_state(1, :idle).game_state.stats.current_state.sp, 1)

      expect(StatusInterpreter, :on_damage, fn :player, 1, info ->
        assert %{damage: 0, coma?: true, hp_after: 1} = info
        :ok
      end)

      reject(&CharacterPersistence.update_stats/3)

      assert {:noreply, ^state} = HealthHandler.apply_coma({:player, 2}, state)
      refute_received {:send, _, _}
    end

    test "does not alter an HP-zero player whose action state is inconsistent" do
      state = build_state(0, :idle)
      reject(&StatusInterpreter.on_damage/3)
      reject(&CharacterPersistence.update_stats/3)

      assert {:noreply, ^state} = HealthHandler.apply_coma({:player, 2}, state)
      refute_received {:send, _, _}
    end

    test "does not resurrect or alter a dead player" do
      state = build_state(0, :dead)
      reject(&StatusInterpreter.on_damage/3)
      reject(&CharacterPersistence.update_stats/3)

      assert {:noreply, ^state} = HealthHandler.apply_coma({:player, 2}, state)
      refute_received {:send, _, _}
    end
  end

  describe "prepared damage metadata" do
    test "preserves source hit metadata while reporting actual HP lost" do
      expect(StatusInterpreter, :on_damage, fn :player, 1, info ->
        assert info.damage == 20
        assert info.element == :fire
        assert info.skill_id == 14
        assert info.hp_after == 0
        :ok
      end)

      HealthHandler.apply_damage(
        30,
        {:mob, 2},
        %{element: :fire, skill_id: 14},
        build_state(20, :idle)
      )
    end

    test "active zero damage interrupts an eligible cast but passive ticks do not" do
      stub(Broadcast, :to_in_range, fn _, _, _, _, _, _ -> :ok end)
      state = casting_state(-500)

      assert {:noreply, passive_state} =
               HealthHandler.apply_damage(1, nil, %{status_tick?: true}, state)

      assert passive_state.game_state.casting == state.game_state.casting
      assert passive_state.game_state.stats.current_state.hp == 99

      assert {:noreply, %{game_state: %{casting: nil}}} =
               HealthHandler.apply_damage(0, {:mob, 2}, %{}, state)
    end

    test "an attack that missed or was blocked does not interrupt a cast" do
      state = casting_state(-500)

      for metadata <- [
            %{dmg_type: :physical},
            %{dmg_type: :physical, blocked?: true},
            %{dmg_type: :magic, magic_rod_miss?: true}
          ] do
        assert {:noreply, after_hit} = HealthHandler.apply_damage(0, {:mob, 2}, metadata, state)
        assert after_hit.game_state.casting == state.game_state.casting, inspect(metadata)
      end
    end
  end

  describe "apply_vanish/4" do
    test "drains percentages of maxima while keeping HP nonlethal" do
      state = build_state(20, :idle)

      assert {:noreply, %{game_state: %{stats: %{current_state: current}}}} =
               HealthHandler.apply_vanish(100, 20, {:player, 2}, state)

      assert current.hp == 1
      assert current.sp == 0
    end

    test "a zero-percent vanish is a no-op" do
      state = build_state(20, :idle)
      assert {:noreply, ^state} = HealthHandler.apply_vanish(0, 0, {:player, 2}, state)
    end
  end

  describe "apply_passive_hp_loss/2" do
    test "stops at 1 HP without notifying statuses of damage" do
      reject(&StatusInterpreter.on_damage/3)
      state = build_state(20, :idle)

      assert {:noreply, %{game_state: %{stats: %{current_state: current}}}} =
               HealthHandler.apply_passive_hp_loss(50, state)

      assert current.hp == 1
    end

    test "a player already at 1 HP loses nothing" do
      state = build_state(1, :idle)
      assert {:noreply, ^state} = HealthHandler.apply_passive_hp_loss(10, state)
    end
  end

  describe "SC_NORECOVER_STATE" do
    test "blocks SP restoration, never a final heal amount" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_norecover_state)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_norecover_state) end)
      state = build_state(20, :idle)

      assert {:noreply, ^state} = HealthHandler.restore_sp(30, state)

      assert {:noreply, %{game_state: %{stats: %{current_state: %{hp: 70}}}}} =
               HealthHandler.apply_heal(50, 2, state)
    end
  end

  describe "set_vitals/2" do
    test "sets absolute HP and SP, bypassing recovery blockers and pushing updates" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_norecover_state)
      state = build_state(70, :idle)

      assert {:noreply, %{game_state: %{stats: %{current_state: current}}}} =
               HealthHandler.set_vitals([hp: :max, sp: 0], state)

      assert current.hp == 100
      assert current.sp == 0
      assert_received {:send, _, {_, %ParamChange{var_id: @sp_hp, value: 100}}}
      assert_received {:send, _, {_, %ParamChange{var_id: sp_id, value: 0}}}
      assert sp_id == StatusParams.sp()
    end

    test "absolute HP 100 overrides a 5000 HP player, HP zero floors at one, and missing keys leave SP unchanged" do
      state = build_state(4_000, :idle)
      stats = state.game_state.stats

      state =
        put_in(state.game_state.stats, %{
          stats
          | derived_stats: %{stats.derived_stats | max_hp: 5_000}
        })

      {:noreply, state} = HealthHandler.set_vitals([hp: 100], state)
      assert state.game_state.stats.current_state.hp == 100
      assert state.game_state.stats.current_state.sp == 10

      {:noreply, state} = HealthHandler.set_vitals([hp: 0], state)
      assert state.game_state.stats.current_state.hp == 1
      assert state.game_state.stats.current_state.sp == 10
    end

    test "a queued Berserk expiry penalty only lowers the owner's live HP to 100" do
      lowered = build_state(1, :idle)
      stats = lowered.game_state.stats

      full =
        put_in(lowered.game_state.stats, %{
          stats
          | current_state: %{stats.current_state | hp: 4_000},
            derived_stats: %{stats.derived_stats | max_hp: 5_000}
        })

      :ok = UnitRegistry.register_unit(:player, 1, PlayerState, full.game_state, self())
      stub(StatusInterpreter, :apply_status, fn :player, 1, :sc_regeneration, _params -> :ok end)

      :ok =
        Berserk.on_expire(
          {:player, 1},
          %StatusEntry{state: %{penalty_armed: true}},
          %{target: %{hp: 4_000}}
        )

      assert_received {:"$gen_cast", {:unit, {:set_vitals, opts}}}

      {:noreply, lowered} = HealthHandler.set_vitals(opts, lowered, :unsaved)
      assert lowered.game_state.stats.current_state.hp == 1

      {:noreply, full} = HealthHandler.set_vitals(opts, full, :unsaved)
      assert full.game_state.stats.current_state.hp == 100
    end

    test "dead player vitals are unchanged" do
      state = build_state(0, :dead)
      assert {:noreply, ^state} = HealthHandler.set_vitals([hp: :max, sp: :max], state)
      refute_received {:send, _, _}
    end
  end

  describe "apply_forced_heal/3" do
    test "restores raw HP and SP through recovery-blocking statuses" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_norecover_state)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_norecover_state) end)

      assert {:noreply, %{game_state: %{stats: %{current_state: current}}}} =
               HealthHandler.apply_forced_heal(20, 30, build_state(70, :idle))

      assert current.hp == 90
      assert current.sp == 40
    end

    test "routes negative HP through passive damage and floors negative SP at zero" do
      test_pid = self()

      stub(StatusInterpreter, :on_damage, fn :player, 1, info ->
        send(test_pid, {:on_damage, info})
        :ok
      end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_forced_heal(-20, -30, build_state(70, :idle))

      assert game_state.stats.current_state.hp == 50
      assert game_state.stats.current_state.sp == 0
      assert game_state.action_state == :idle
      assert_received {:on_damage, %{passive?: true, damage: 20}}
    end

    test "negative HP beyond the current HP kills" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_forced_heal(-100, 0, build_state(70, :idle))

      assert game_state.action_state == :dead
    end

    test "Frenzy does not stop it" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_berserk)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_berserk) end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_forced_heal(20, 0, build_state(70, :idle))

      assert game_state.stats.current_state.hp == 90
    end
  end

  describe "apply_script_vitals/2 with an item heal" do
    test "scales the amounts by the recipient's item heal bonus and heals through Frenzy" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_berserk)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_berserk) end)
      state = put_in(build_state(10, :idle).game_state.stats.base_stats, %{vit: 25, int: 0})

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:item_heal, 501, 20, 0}, state)

      assert game_state.stats.current_state.hp == 40
    end

    test "a negative item heal is damage that can kill" do
      state = put_in(build_state(70, :idle).game_state.stats.base_stats, %{vit: 50, int: 0})

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:item_heal, 12_346, -100, 0}, state)

      assert game_state.action_state == :dead
    end
  end

  describe "apply_script_vitals/2 with a percent heal" do
    test "heals a percent of the maxima, at least 1" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:percent_heal, 10, 1}, build_state(50, :idle))

      assert game_state.stats.current_state.hp == 60
      assert game_state.stats.current_state.sp == 11
    end

    test "Frenzy refuses the HP but not the SP" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_berserk)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_berserk) end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:percent_heal, 10, 10}, build_state(50, :idle))

      assert game_state.stats.current_state.hp == 50
      assert game_state.stats.current_state.sp == 15
    end

    test "negative percents are passive damage that stops at 1 HP" do
      test_pid = self()

      stub(StatusInterpreter, :on_damage, fn :player, 1, info ->
        send(test_pid, {:on_damage, info})
        :ok
      end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:percent_heal, -10, -10}, build_state(5, :idle))

      assert game_state.stats.current_state.hp == 1
      assert game_state.stats.current_state.sp == 5
      assert game_state.action_state == :idle
      assert_received {:on_damage, %{passive?: true, damage: 4}}
    end

    test "-100 HP kills" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:percent_heal, -100, 0}, build_state(70, :idle))

      assert game_state.action_state == :dead
    end

    test "crossed signs heal one side and drain the other, clamping the rates" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals(
                 {:percent_heal, 150, -10},
                 build_state(50, :idle)
               )

      assert game_state.stats.current_state.hp == 100
      assert game_state.stats.current_state.sp == 5
    end

    test "No Recovery cancels both sides, damage included" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_norecover_state)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_norecover_state) end)
      state = build_state(50, :idle)

      assert {:noreply, ^state} =
               HealthHandler.apply_script_vitals({:percent_heal, 10, -10}, state)
    end

    @tag game_mode: :renewal
    test "renewal: Asura recovery cancels the SP side" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_extremityfist)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_extremityfist) end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:percent_heal, 10, 10}, build_state(50, :idle))

      assert game_state.stats.current_state.hp == 60
      assert game_state.stats.current_state.sp == 10
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal: Asura recovery leaves the SP side" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_extremityfist)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_extremityfist) end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_script_vitals({:percent_heal, 10, 10}, build_state(50, :idle))

      assert game_state.stats.current_state.sp == 15
    end

    test "a dead player is not healed" do
      state = build_state(0, :dead)

      assert {:noreply, ^state} =
               HealthHandler.apply_script_vitals({:percent_heal, 50, 50}, state)
    end
  end

  describe "apply_heal/3" do
    test "publishes healed HP with the unchanged SP/AP maxima" do
      state = build_state(70, :idle)
      game_state = %{state.game_state | party_id: 7, character_name: "Aesir"}

      expect(Manager, :sync_member, fn 7, 1, member ->
        assert %Member{
                 hp: 90,
                 max_hp: 100,
                 sp: 10,
                 max_sp: 50,
                 ap: 0,
                 max_ap: 0
               } = member

        {:ok, %{}}
      end)

      assert {:noreply, %{game_state: %{stats: %{current_state: %{hp: 90}}}}} =
               HealthHandler.apply_heal(20, nil, %{state | game_state: game_state})
    end

    test "raises HP and pushes an SP_HP update" do
      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_heal(20, nil, build_state(70, :idle))

      assert game_state.stats.current_state.hp == 90
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: 90}}}
    end

    test "clamps HP at max_hp" do
      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_heal(30, nil, build_state(90, :idle))

      assert game_state.stats.current_state.hp == 100
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: 100}}}
    end

    test "is a no-op when the player is dead" do
      state = build_state(0, :dead)

      assert {:noreply, ^state} = HealthHandler.apply_heal(50, nil, state)
      refute_received {:send, _, _}
    end

    test "is a no-op when amount is zero or negative" do
      state = build_state(70, :idle)

      assert {:noreply, ^state} = HealthHandler.apply_heal(0, nil, state)
      assert {:noreply, ^state} = HealthHandler.apply_heal(-10, nil, state)
    end

    test "does not trigger death or cast interrupt" do
      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_heal(20, nil, build_state(50, :idle))

      assert game_state.action_state == :idle
      assert game_state.stats.current_state.hp == 70
    end

    test "takes a final amount without the target's heal rates" do
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1 ->
        %{received_heal_rate: 50}
      end)

      state =
        50
        |> build_state(:idle)
        |> put_in(
          [
            Access.key!(:game_state),
            Access.key!(:stats),
            Access.key!(:modifiers),
            Access.key!(:equipment)
          ],
          %{heal_power2: 30}
        )

      {:noreply, %{game_state: game_state}} = HealthHandler.apply_heal(20, nil, state)

      assert game_state.stats.current_state.hp == 70
    end

    test "a player in Frenzy refuses an ordinary heal but takes a passive one" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_berserk, val1: 1)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_berserk) end)
      state = build_state(50, :idle)

      assert {:noreply, ^state} = HealthHandler.apply_heal(20, nil, state)

      assert {:noreply, %{game_state: %{stats: %{current_state: %{hp: 70}}}}} =
               HealthHandler.apply_heal({:passive, 20}, nil, state)
    end

    test "persists the updated HP asynchronously" do
      expect(CharacterPersistence, :update_stats, fn 1, %{hp: 90}, [async: true] ->
        {:ok, %Character{}}
      end)

      HealthHandler.apply_heal(20, nil, build_state(70, :idle))
    end

    test "a thrown potion restores its final HP and SP with no rate of the recipient" do
      state = build_recalculable_state(50, :idle, %{learned_skills: %{227 => 2, 4 => 10}})
      state = put_in(state.game_state.stats.base_stats.vit, 10)
      :ok = StatusStorage.apply_status(:player, 1, :sc_inchealrate, val1: 50)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_inchealrate) end)

      sp = state.game_state.stats.current_state.sp + 5

      assert {:noreply, %{game_state: %{stats: %{current_state: %{hp: 70, sp: ^sp}}}}} =
               HealthHandler.apply_heal({:potion, 20, 5}, nil, state)
    end

    test "Frenzy refuses a thrown potion's HP, not its SP" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_berserk)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_berserk) end)
      state = build_recalculable_state(50, :idle, %{})

      sp = state.game_state.stats.current_state.sp + 5

      assert {:noreply, %{game_state: %{stats: %{current_state: %{hp: 50, sp: ^sp}}}}} =
               HealthHandler.apply_heal({:potion, 20, 5}, nil, state)
    end

    test "a negative thrown potion is passive damage, through Frenzy, and drains SP" do
      test_pid = self()
      :ok = StatusStorage.apply_status(:player, 1, :sc_berserk)
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_berserk) end)

      stub(StatusInterpreter, :on_damage, fn :player, 1, info ->
        send(test_pid, {:on_damage, info})
        :ok
      end)

      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_heal({:potion, -20, -500}, nil, build_state(70, :idle))

      assert game_state.stats.current_state.hp == 50
      assert game_state.stats.current_state.sp == 0
      assert game_state.action_state == :idle
      assert_received {:on_damage, %{passive?: true, damage: 20}}
    end

    test "a negative thrown potion beyond the current HP kills" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.apply_heal({:potion, -100, 0}, nil, build_state(70, :idle))

      assert game_state.action_state == :dead
    end
  end

  describe "consume_sp/2" do
    test "publishes consumed SP with the complete resource projection" do
      state = build_state(100, :idle)
      game_state = %{state.game_state | party_id: 7, character_name: "Aesir"}

      expect(Manager, :sync_member, fn 7, 1, member ->
        assert %Member{
                 hp: 100,
                 max_hp: 100,
                 sp: 6,
                 max_sp: 50,
                 ap: 0,
                 max_ap: 0
               } = member

        {:ok, %{}}
      end)

      assert {:noreply, %{game_state: %{stats: %{current_state: %{sp: 6}}}}} =
               HealthHandler.consume_sp(4, %{state | game_state: game_state})
    end

    test "floors the drain at 0 rather than going negative" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.consume_sp(20, build_state(100, :idle))

      assert game_state.stats.current_state.sp == 0
    end

    test "sends only the SP ParamChange and persists only sp" do
      test_pid = self()

      expect(CharacterPersistence, :update_stats, fn 1, stats, opts ->
        send(test_pid, {:persist, stats, opts})
        {:ok, %Character{}}
      end)

      HealthHandler.consume_sp(4, build_state(100, :idle))

      sp_id = StatusParams.sp()
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: ^sp_id, value: 6}}}
      refute_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp}}}
      assert_received {:persist, %{sp: 6}, [async: true]}
    end

    test "a non-positive drain is a no-op with no side effects" do
      reject(&CharacterPersistence.update_stats/3)
      state = build_state(100, :idle)

      assert {:noreply, ^state} = HealthHandler.consume_sp(0, state)
      assert {:noreply, ^state} = HealthHandler.consume_sp(-5, state)
      refute_received {:send, _, _}
    end
  end

  describe "zap_hp/2" do
    test "takes HP below the current amount and never kills" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.zap_hp(30, build_state(100, :idle))

      assert game_state.stats.current_state.hp == 70

      state = build_state(100, :idle)
      assert {:noreply, ^state} = HealthHandler.zap_hp(100, state)
    end

    test "ends Berserk once it leaves 100 HP or less" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_berserk)

      on_exit(fn ->
        StatusStorage.remove_status(:player, 1, :sc_berserk)
        StatusStorage.remove_status(:player, 1, :sc_regeneration)
      end)

      assert {:noreply, _state} = HealthHandler.zap_hp(49, build_state(150, :idle))
      assert StatusStorage.has_status?(:player, 1, :sc_berserk)

      assert {:noreply, _state} = HealthHandler.zap_hp(50, build_state(150, :idle))
      refute StatusStorage.has_status?(:player, 1, :sc_berserk)
    end
  end

  describe "restore_sp/2" do
    test "ceils the restore at max_sp" do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.restore_sp(100, build_state(100, :idle))

      assert game_state.stats.current_state.sp == 50
    end

    test "a non-positive restore is a no-op with no side effects" do
      reject(&CharacterPersistence.update_stats/3)
      state = build_state(100, :idle)

      assert {:noreply, ^state} = HealthHandler.restore_sp(0, state)
      refute_received {:send, _, _}
    end
  end

  describe "try_consume_sp/2" do
    test "deducts SP when the full amount is available" do
      assert {:reply, :ok, %{game_state: game_state}} =
               HealthHandler.try_consume_sp(6, build_state(100, :idle))

      assert game_state.stats.current_state.sp == 4
    end

    test "leaves SP unchanged when the full amount is unavailable" do
      state = build_state(100, :idle)
      reject(&CharacterPersistence.update_stats/3)

      assert {:reply, {:error, :insufficient_sp}, ^state} =
               HealthHandler.try_consume_sp(11, state)

      refute_received {:send, _, _}
    end
  end

  describe "debit_energy_coat/3" do
    test "debits SP and sums the generation's debits in the same commit" do
      {:noreply, state} = HealthHandler.debit_energy_coat(7, 3, build_state(100, :idle))
      {:noreply, state} = HealthHandler.debit_energy_coat(7, 2, state)

      assert state.game_state.stats.current_state.sp == 5
      assert state.game_state.stats.current_state.coat_debits == {7, 5}
    end

    test "a newer generation restarts the total and an older one leaves it" do
      {:noreply, state} = HealthHandler.debit_energy_coat(7, 3, build_state(100, :idle))
      {:noreply, state} = HealthHandler.debit_energy_coat(9, 2, state)
      {:noreply, state} = HealthHandler.debit_energy_coat(7, 4, state)

      assert state.game_state.stats.current_state.sp == 1
      assert state.game_state.stats.current_state.coat_debits == {9, 2}
    end

    test "clamps SP at zero" do
      {:noreply, state} = HealthHandler.debit_energy_coat(7, 12, build_state(100, :idle))

      assert state.game_state.stats.current_state.sp == 0
      assert state.game_state.stats.current_state.coat_debits == {7, 12}
    end
  end

  describe "pay_status_upkeep/4" do
    setup do
      :ok = StatusStorage.apply_status(:player, 1, :sc_hiding, val1: 1)
      %{generation: StatusStorage.get_status(:player, 1, :sc_hiding).generation}
    end

    test "commits the SP a paid charge of the held generation leaves", %{generation: generation} do
      assert {:noreply, %{game_state: game_state}} =
               HealthHandler.pay_status_upkeep(:sc_hiding, generation, 3, build_state(100, :idle))

      assert game_state.stats.current_state.sp == 7
      assert StatusStorage.has_status?(:player, 1, :sc_hiding)
    end

    test "keeps SP and ends the status when the charge cannot be paid", %{generation: generation} do
      state = build_state(100, :idle)

      assert {:noreply, ^state} =
               HealthHandler.pay_status_upkeep(:sc_hiding, generation, 11, state)

      refute StatusStorage.has_status?(:player, 1, :sc_hiding)
    end

    test "charges nothing for a generation that is no longer held", %{generation: generation} do
      state = build_state(100, :idle)

      assert {:noreply, ^state} =
               HealthHandler.pay_status_upkeep(:sc_hiding, generation + 1, 3, state)

      assert StatusStorage.has_status?(:player, 1, :sc_hiding)
    end
  end

  describe "try_consume_vitals/2" do
    test "deducts HP and SP together when both are available" do
      assert {:reply, :ok, %{game_state: game_state}} =
               HealthHandler.try_consume_vitals([hp: 30, sp: 4], build_state(100, :idle))

      assert game_state.stats.current_state.hp == 70
      assert game_state.stats.current_state.sp == 6
    end

    test "refuses when HP would not stay above the cost" do
      state = build_state(30, :idle)
      reject(&CharacterPersistence.update_stats/3)

      assert {:reply, {:error, :insufficient}, ^state} =
               HealthHandler.try_consume_vitals([hp: 30, sp: 4], state)
    end

    test "refuses when SP is short and leaves HP untouched" do
      state = build_state(100, :idle)
      reject(&CharacterPersistence.update_stats/3)

      assert {:reply, {:error, :insufficient}, ^state} =
               HealthHandler.try_consume_vitals([hp: 30, sp: 11], state)
    end
  end

  describe "resurrect/3" do
    test "ordinary revival restores only the requested HP and keeps the remaining SP" do
      sp_param = StatusParams.sp()

      assert {:reply, :ok, revived} = HealthHandler.resurrect(2_001, 10, build_state(0, :dead))
      assert %CurrentState{hp: 10, sp: 10} = revived.game_state.stats.current_state
      refute_received {:send, _, {_, %ParamChange{var_id: ^sp_param}}}
    end

    for percent <- [10, 50] do
      test "full recovery restores and publishes both vitals on a #{percent} percent revival" do
        state =
          put_in(build_state(0, :dead).game_state.stats.modifiers.equipment, %{
            restart_full_recover: 1
          })

        expect(CharacterPersistence, :update_stats, fn 1, fields, [async: true] ->
          send(self(), {:persisted, fields})
          {:ok, %Character{}}
        end)

        sp_param = StatusParams.sp()
        assert {:reply, :ok, revived} = HealthHandler.resurrect(2_001, unquote(percent), state)
        assert %CurrentState{hp: 100, sp: 50} = revived.game_state.stats.current_state
        assert_received {:send, _, {_, %ParamChange{var_id: @sp_hp, value: 100}}}
        assert_received {:send, _, {_, %ParamChange{var_id: ^sp_param, value: 50}}}
        assert_received {:persisted, %{hp: 100, sp: 50}}
        Process.cancel_timer(revived.game_state.invincible_timer)
      end
    end

    test "revives a corpse at 10 percent HP" do
      assert {:reply, :ok, %{game_state: game_state}} =
               HealthHandler.resurrect(2_001, 10, build_state(0, :dead))

      assert game_state.action_state == :idle
      assert game_state.stats.current_state.hp == 10
    end

    test "starts the revived player's invincibility" do
      assert {:reply, :ok, %{game_state: game_state}} =
               HealthHandler.resurrect(2_001, 10, build_state(0, :dead))

      assert is_reference(game_state.invincible_timer)
      Process.cancel_timer(game_state.invincible_timer)
    end

    test "restores each rAthena Resurrection percentage" do
      for {percent, hp} <- [{10, 10}, {30, 30}, {50, 50}, {80, 80}] do
        assert {:reply, :ok, %{game_state: game_state}} =
                 HealthHandler.resurrect(2_001, percent, build_state(0, :dead))

        assert game_state.stats.current_state.hp == hp
      end
    end

    test "synchronizes, persists, and broadcasts the existing Resurrect packet" do
      expect(CharacterPersistence, :update_stats, fn 1, %{hp: 80}, [async: true] ->
        {:ok, %Character{}}
      end)

      expect(Broadcast, :to_visible_players, fn game_state, %Resurrect{gid: 1, type: 0} ->
        assert game_state.action_state == :idle
        :ok
      end)

      assert {:reply, :ok, _state} = HealthHandler.resurrect(2_001, 80, build_state(0, :dead))
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: 80}}}
      assert_received {:send, _channel, {_tag, %Resurrect{gid: 1, type: 0}}}
    end

    test "rejects a target that is no longer a corpse" do
      state = build_state(100, :idle)
      reject(&CharacterPersistence.update_stats/3)
      reject(&Broadcast.to_visible_players/2)

      assert {:reply, {:error, :stale_target}, ^state} = HealthHandler.resurrect(2_001, 30, state)
      refute_received {:send, _, _}
    end
  end

  describe "death EXP penalty" do
    test "subtracts the computed base/job loss, pushes the exp params and persists" do
      stub(Leveling, :death_penalty, fn _prog, 100, 100 -> {10, 5} end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.action_state == :dead
      assert game_state.stats.progression.base_exp == 90
      assert game_state.stats.progression.job_exp == 35
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_base_exp, value: 90}}}
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_job_exp, value: 35}}}
    end

    test "persists the reduced exp to the character row" do
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {10, 5} end)

      expect(CharacterPersistence, :update_character, fn 1,
                                                         %{base_exp: 90, job_exp: 35},
                                                         [async: true] ->
        {:ok, %Character{}}
      end)

      HealthHandler.apply_damage(
        150,
        2001,
        build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
      )
    end

    test "skips entirely when the config rate is 0" do
      stub(Config, :death_penalty_base, fn -> 0 end)
      stub(Config, :death_penalty_job, fn -> 0 end)
      reject(&Leveling.death_penalty/3)
      refute_exp_persisted()

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.stats.progression.base_exp == 100
      assert game_state.stats.progression.job_exp == 40
    end

    test "skips when the dying player carries no_death_penalty" do
      :ok = StatusStorage.apply_status(:player, 1, :sc_lifeinsurance)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1 ->
        if StatusStorage.has_status?(:player, 1, :sc_lifeinsurance) do
          %{no_death_penalty: 1}
        else
          %{}
        end
      end)

      reject(&Leveling.death_penalty/3)
      refute_exp_persisted()

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_recalculable_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.stats.progression.base_exp == 100
      assert game_state.stats.progression.job_exp == 40
      assert StatusStorage.has_status?(:player, 1, :sc_lifeinsurance)
    end

    test "does not persist when the computed loss is zero" do
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)
      refute_exp_persisted()

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.stats.progression.base_exp == 100
      assert game_state.stats.progression.job_exp == 40
    end

    test "Novice, High Novice and Baby are exempt, Super Novice is not" do
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {10, 5} end)

      for {job_id, base_exp} <- [{0, 100}, {4001, 100}, {4023, 100}, {23, 90}] do
        {:noreply, %{game_state: game_state}} =
          HealthHandler.apply_damage(
            150,
            2001,
            build_recalculable_state(100, :idle, %{
              base_level: 50,
              base_exp: 100,
              job_exp: 40,
              job_id: job_id
            })
          )

        assert game_state.stats.progression.base_exp == base_exp
      end
    end

    test "skips on a noexppenalty map" do
      :ok = MapFlags.set_runtime("prontera", :noexppenalty, true)
      reject(&Leveling.death_penalty/3)
      refute_exp_persisted()

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.stats.progression.base_exp == 100
    end

    test "skips on a castle outside the siege" do
      :ok = MapFlags.set_runtime("prontera", :gvg_castle, true)
      reject(&Leveling.death_penalty/3)
      refute_exp_persisted()

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.stats.progression.base_exp == 100
    end

    test "skips when death_penalty_type is 0" do
      stub(Config, :death_penalty_type, fn -> 0 end)
      reject(&Leveling.death_penalty/3)
      refute_exp_persisted()

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.stats.progression.base_exp == 100
    end

    test "death_penalty_type 2 takes the percentage of the exp into the level" do
      stub(Config, :death_penalty_type, fn -> 2 end)
      reject(&Leveling.death_penalty/3)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          2001,
          build_state(100, :idle, %{base_exp: 1000, job_exp: 500, job_id: 1})
        )

      assert game_state.stats.progression.base_exp == 990
      assert game_state.stats.progression.job_exp == 495
    end
  end

  describe "death penalty insurance and zeny" do
    test "a New Insurance is consumed instead of the exp" do
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {10, 5} end)
      insurance = %InventoryItem{id: 9, nameid: 6413, amount: 2}
      refute_exp_persisted()

      expect(InventoryOps, :remove, fn 1, _inventory, 3, 1 ->
        {:ok, %{3 => %{insurance | amount: 1}}, {:reduced, 3, 1}}
      end)

      state = build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
      state = put_in(state.game_state.inventory, %{3 => insurance})

      {:noreply, %{game_state: game_state}} = HealthHandler.apply_damage(150, 2001, state)

      assert game_state.stats.progression.base_exp == 100
      assert game_state.inventory[3].amount == 1
      assert_received {:send, _channel, {_tag, %ItemRemoved{amount: 1, reason: 1}}}
    end

    test "zeny_penalty takes rate/10000 of the zeny, not on nozenypenalty maps" do
      stub(Config, :zeny_penalty, fn -> 150 end)
      state = build_state(100, :idle, %{job_id: 1})
      state = put_in(state.game_state.zeny, 1000)

      {:noreply, %{game_state: game_state}} = HealthHandler.apply_damage(150, 2001, state)
      assert game_state.zeny == 985

      :ok = MapFlags.set_runtime("prontera", :nozenypenalty, true)
      {:noreply, %{game_state: game_state}} = HealthHandler.apply_damage(150, 2001, state)
      assert game_state.zeny == 1000
    end
  end

  describe "PvP death rules" do
    test "gvg takes precedence over pvp and skips penalties and counters" do
      :ok = MapFlags.set_runtime("prontera", :gvg, true)
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      reject(&Leveling.death_penalty/3)
      refute_exp_persisted()

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          {:player, 2001},
          build_state(100, :idle, %{base_exp: 100, job_exp: 40})
        )

      assert game_state.action_state == :dead
      assert game_state.stats.progression.base_exp == 100
      assert game_state.stats.progression.job_exp == 40
      assert game_state.pvp_point == 0
      assert game_state.pvp_lost == 0
    end

    test "pvp lethal death by a player applies the penalty, records the loss, and credits the killer" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      :ok = PubSub.subscribe(Aesir.PubSub, "player:2001")
      test_pid = self()

      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {10, 5} end)

      stub(CharacterPersistence, :update_character, fn id, fields, opts ->
        send(test_pid, {:update_character, id, fields, opts})
        {:ok, %Character{}}
      end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(
          150,
          {:player, 2001},
          build_state(100, :idle, %{base_exp: 100, job_exp: 40, job_id: 1})
        )

      assert game_state.action_state == :dead
      assert game_state.stats.progression.base_exp == 90
      assert game_state.stats.progression.job_exp == 35
      assert game_state.pvp_point == -5
      assert game_state.pvp_lost == 1

      assert_received {:update_character, 1, %{base_exp: 90, job_exp: 35}, [async: true]}
      assert_received {:update_character, 1, %{pvp_point: -5, pvp_lost: 1}, [async: true]}
      assert_received {:combat, {:pvp_kill_credit, 2001}}
    end

    test "self-kill persists the loss before queuing own credit" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      :ok = PubSub.subscribe(Aesir.PubSub, "player:1")
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)

      expect(CharacterPersistence, :update_character, fn 1,
                                                         %{pvp_point: -5, pvp_lost: 1},
                                                         [async: false] ->
        {:ok, %Character{}}
      end)

      assert {:noreply, %{game_state: %{pvp_point: -5, pvp_lost: 1}}} =
               HealthHandler.apply_damage(150, {:player, 1}, build_state(100, :idle))

      assert_received {:combat, {:pvp_kill_credit, 1}}
    end

    test "failed self-loss persistence logs and suppresses credit" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      :ok = PubSub.subscribe(Aesir.PubSub, "player:1")
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)

      expect(CharacterPersistence, :update_character, fn 1,
                                                         %{pvp_point: -5, pvp_lost: 1},
                                                         [async: false] ->
        {:error, :database_unavailable}
      end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:noreply, %{game_state: %{pvp_point: -5, pvp_lost: 1}}} =
                   HealthHandler.apply_damage(150, {:player, 1}, build_state(100, :idle))

          refute_received {:combat, {:pvp_kill_credit, 1}}
        end)

      assert log =~ "Failed to persist PvP loss for character 1: :database_unavailable"
    end

    test "pvp lethal death by a mob records the loss but credits nobody" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      :ok = PubSub.subscribe(Aesir.PubSub, "player:99")
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)

      expect(CharacterPersistence, :update_character, fn 1,
                                                         %{pvp_point: -5, pvp_lost: 1},
                                                         [
                                                           async: true
                                                         ] ->
        {:ok, %Character{}}
      end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(150, {:mob, 99}, build_state(100, :idle))

      assert game_state.pvp_point == -5
      assert game_state.pvp_lost == 1
      refute_received {:combat, {:pvp_kill_credit, _}}
    end

    test "pvp lethal death with no attacker records the loss but credits nobody" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)

      expect(CharacterPersistence, :update_character, fn 1,
                                                         %{pvp_point: -5, pvp_lost: 1},
                                                         [
                                                           async: true
                                                         ] ->
        {:ok, %Character{}}
      end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.apply_damage(150, nil, build_state(100, :idle))

      assert game_state.pvp_point == -5
      assert game_state.pvp_lost == 1
      refute_received {:combat, {:pvp_kill_credit, _}}
    end

    test "pvp kill credit is a no-op when the killer has no live subscriber" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)

      expect(CharacterPersistence, :update_character, fn 1,
                                                         %{pvp_point: -5, pvp_lost: 1},
                                                         [
                                                           async: true
                                                         ] ->
        {:ok, %Character{}}
      end)

      assert {:noreply, %{game_state: %{action_state: :dead, pvp_point: -5, pvp_lost: 1}}} =
               HealthHandler.apply_damage(150, {:player, 999}, build_state(100, :idle))
    end
  end

  describe "the respawn the server forces" do
    setup do
      stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)
      stub(CharacterPersistence, :update_character, fn _, _, _ -> {:ok, %Character{}} end)

      stub(WarpHandler, :warp, fn state, map, _x, _y ->
        send(self(), {:warp_called, map})
        {:ok, state}
      end)

      :ok
    end

    test "comes a second after a death below 0 PvP points or on a castle, and after no other" do
      ordinary = die(build_state(100, :idle))
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      zero = die(put_in(build_state(100, :idle).game_state.pvp_point, 5))
      :ok = MapFlags.set_runtime("prontera", :pvp_nocalcrank, true)
      unscored = die(build_state(100, :idle))

      assert {0, 0, 0} ==
               {ordinary.game_state.pvp_point, zero.game_state.pvp_point,
                unscored.game_state.pvp_point}

      refute_receive {:combat, :forced_respawn}, 1_100

      :ok = MapFlags.set_runtime("prontera", :pvp_nocalcrank, false)
      below = die(put_in(build_state(100, :idle).game_state.pvp_point, 4))
      assert below.game_state.pvp_point == -1
      :ok = MapFlags.set_runtime("prontera", :pvp, false)
      :ok = MapFlags.set_runtime("prontera", :gvg_castle, true)
      die(build_state(100, :idle))

      refute_received {:combat, :forced_respawn}
      assert_receive {:combat, :forced_respawn}, 1_500
      assert_receive {:combat, :forced_respawn}, 1_500
    end

    test "clears the PvP points and warps the corpse to its save point" do
      state = put_in(build_state(0, :dead).game_state.pvp_point, -5)

      {:noreply, respawned} = HealthHandler.forced_respawn(state)

      assert %{pvp_point: 0, action_state: :idle} = respawned.game_state
      assert_received {:warp_called, "save_map"}
    end

    test "only clears the points of a player who is no longer dead" do
      state = put_in(build_state(100, :idle).game_state.pvp_point, -5)

      {:noreply, after_timer} = HealthHandler.forced_respawn(state)

      assert after_timer.game_state.pvp_point == 0
      refute_received {:warp_called, _map}
    end

    defp die(state) do
      {:noreply, dead} = HealthHandler.apply_damage(150, nil, state)
      dead
    end
  end

  test "a Homunculus's and a player's monster's PvP kill credits the owner" do
    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    stub(Leveling, :death_penalty, fn _prog, _b, _j -> {0, 0} end)
    stub(CharacterPersistence, :update_character, fn _, _, _ -> {:ok, %Character{}} end)

    homunculus =
      build(:homunculus_state, owner_character_id: 2_002, lifecycle: :active, world_gid: 7_001)

    summon = build(:mob_state, instance_id: 7_002, owner_player_id: 2_003)

    :ok =
      UnitRegistry.register_unit(
        :homunculus,
        homunculus.world_gid,
        homunculus.__struct__,
        homunculus,
        self()
      )

    :ok =
      UnitRegistry.register_unit(:mob, summon.instance_id, summon.__struct__, summon, self())

    for {killer, owner} <- [
          {{:homunculus, homunculus.world_gid}, 2_002},
          {{:mob, summon.instance_id}, 2_003}
        ] do
      :ok = PubSub.subscribe(Aesir.PubSub, "player:#{owner}")
      {:noreply, _state} = HealthHandler.apply_damage(150, killer, build_state(100, :idle))
      assert_received {:combat, {:pvp_kill_credit, ^owner}}
    end
  end

  test "death ends the NPC dialog the player had open" do
    script = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
    lock = {script, Process.monitor(script), 0x5000_0001}
    state = %{build_state(100, :idle) | interaction_lock: lock}

    {:noreply, dead} = HealthHandler.apply_damage(150, nil, state)

    assert dead.interaction_lock == nil
    watch = Process.monitor(script)
    assert_receive {:DOWN, ^watch, :process, ^script, _reason}
  end

  test "a corpse is saved with the HP and SP it respawns with" do
    test_pid = self()

    stub(CharacterPersistence, :update_stats, fn 1, fields, _opts ->
      send(test_pid, {:saved, fields})
      {:ok, %Character{}}
    end)

    {:noreply, dead} =
      HealthHandler.apply_damage(150, nil, build_state(100, :idle, %{job_id: 1}))

    assert dead.game_state.stats.current_state.hp == 0
    assert_received {:saved, %{hp: 0}}
    assert_received {:saved, %{hp: 1, sp: 10}}
  end

  describe "handle_restart/2" do
    test "publishes the restored HP and SP before the save-point warp" do
      stub(WarpHandler, :warp, fn warp_state, _save_map, _save_x, _save_y ->
        {:ok, warp_state}
      end)

      state = build_state(0, :dead)
      game_state = %{state.game_state | party_id: 7, character_name: "Aesir"}

      expect(Manager, :sync_member, fn 7, 1, member ->
        assert %Member{
                 hp: 51,
                 max_hp: 100,
                 sp: 10,
                 max_sp: 50,
                 ap: 0,
                 max_ap: 0
               } = member

        {:ok, %{}}
      end)

      assert {:noreply, %{game_state: %{stats: %{current_state: %{hp: 51, sp: 10}}}}} =
               HealthHandler.handle_restart(0, %{state | game_state: game_state})
    end

    test "stands a dead player up with little HP and warps them to their save point" do
      stub(WarpHandler, :warp, fn warp_state, save_map, save_x, save_y ->
        send(self(), {:warp_called, save_map, save_x, save_y})
        {:ok, warp_state}
      end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.handle_restart(0, build_state(0, :dead))

      assert game_state.action_state == :idle
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: 51}}}
      assert_received {:warp_called, "save_map", 60, 70}
      refute_received {:send, _res_channel, {_res_tag, %Resurrect{}}}
    end

    test "gives half the HP to the Novice line only, 2 HP to others, and keeps the SP" do
      stub(WarpHandler, :warp, fn state, _map, _x, _y -> {:ok, state} end)

      for {job, hp} <- [novice: 51, novice_high: 51, super_novice: 2, swordman: 2, knight: 2],
          {sp, respawn_sp} <- [{10, 10}, {0, 1}] do
        {:ok, job_id} = AvailableJobs.job_name_to_id(job)
        state = build_state(0, :dead, %{job_id: job_id})
        state = put_in(state.game_state.stats.current_state.sp, sp)

        {:noreply, %{game_state: game_state}} = HealthHandler.handle_restart(0, state)

        assert %{hp: ^hp, sp: ^respawn_sp} = game_state.stats.current_state
      end
    end

    test "full recovery equipment restores all HP and SP" do
      stub(WarpHandler, :warp, fn state, _map, _x, _y -> {:ok, state} end)
      state = build_state(0, :dead, %{job_id: 1})
      state = put_in(state.game_state.stats.modifiers.equipment, %{restart_full_recover: 1})

      {:noreply, %{game_state: game_state}} = HealthHandler.handle_restart(0, state)

      assert %{hp: 100, sp: 50} = game_state.stats.current_state
    end

    test "warps a player who died in a castle under siege to the save point too" do
      :ok = MapFlags.set_runtime("prontera", :gvg, true)

      stub(WarpHandler, :warp, fn warp_state, dest_map, x, y ->
        send(self(), {:warp_called, dest_map, x, y})
        {:ok, warp_state}
      end)

      {:noreply, _state} = HealthHandler.handle_restart(0, build_state(0, :dead))

      assert_received {:warp_called, "save_map", 60, 70}
    end

    test "falls back to resurrecting in place when the save-point warp fails" do
      stub(WarpHandler, :warp, fn _state, _map, _x, _y -> {:error, :map_not_found} end)

      {:noreply, %{game_state: game_state}} =
        HealthHandler.handle_restart(0, build_state(0, :dead))

      assert game_state.action_state == :idle
      assert game_state.stats.current_state.hp == 51
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: 51}}}
      assert_received {:send, _res_channel, {_res_tag, %Resurrect{gid: 1}}}
    end

    test "does nothing when respawn is requested by a living player" do
      state = build_state(100, :idle)

      assert {:noreply, ^state} = HealthHandler.handle_restart(0, state)
    end

    test "disconnects the session on char-select (type 1)" do
      state = build_state(100, :idle)

      assert {:stop, :normal, ^state} = HealthHandler.handle_restart(1, state)
    end

    test "refuses char-select while cloaked and keeps the session" do
      on_exit(fn -> StatusStorage.remove_status(:player, 1, :sc_cloaking) end)
      :ok = StatusStorage.apply_status(:player, 1, :sc_cloaking, val1: 3)
      state = build_state(100, :idle)

      assert {:noreply, ^state} = HealthHandler.handle_restart(1, state)
      assert_received {:send, _channel, {_tag, %RespawnResult{type: 1, ok: false}}}
    end

    test "refuses char-select within 10 s of a combat action" do
      state = %{build_state(100, :idle) | canlog_at: System.monotonic_time(:millisecond)}

      assert {:noreply, ^state} = HealthHandler.handle_restart(1, state)
      assert_received {:send, _channel, {_tag, %RespawnResult{type: 1, ok: false}}}
    end

    test "allows char-select once the combat window has passed" do
      state = %{build_state(100, :idle) | canlog_at: System.monotonic_time(:millisecond) - 10_001}

      assert {:stop, :normal, ^state} = HealthHandler.handle_restart(1, state)
      refute_received {:send, _channel, {_tag, %RespawnResult{}}}
    end
  end

  # A live :casting state whose phase is driven by `fixed_offset`: negative =
  # variable phase, positive = fixed phase.
  defp casting_state(fixed_offset) do
    state = build_state(100, :idle)
    now = System.monotonic_time(:millisecond)
    token = make_ref()
    timer_ref = Process.send_after(self(), {:cast_complete, token}, 60_000)

    context = %{
      skill_id: 14,
      skill_level: 10,
      target: :self,
      element: :water,
      started_at: now,
      fixed_until: now + fixed_offset,
      total_until: now + 60_000,
      timer_ref: timer_ref,
      token: token,
      interruptible: true
    }

    {:ok, casting} = PlayerState.transition_to(state.game_state, :casting, context)
    %{state | game_state: casting}
  end

  # A death still persists its death counter; only the EXP must stay unsaved.
  defp refute_exp_persisted do
    stub(CharacterPersistence, :update_character, fn _id, fields, _opts ->
      refute Map.has_key?(fields, :base_exp) or Map.has_key?(fields, :job_exp)
      {:ok, %Character{}}
    end)
  end

  defp build_state(hp, action_state, progression_attrs \\ %{}) do
    progression =
      struct(
        PlayerProgression,
        Map.merge(
          %{base_level: 1, job_level: 1, base_exp: 0, job_exp: 0, job_id: 0},
          progression_attrs
        )
      )

    stats = %Stats{
      current_state: %CurrentState{hp: hp, sp: 10},
      derived_stats: %DerivedStats{max_hp: 100, max_sp: 50, aspd: 150},
      progression: progression
    }

    game_state = %PlayerState{
      character_id: 1,
      account_id: 100,
      action_state: action_state,
      x: 50,
      y: 50,
      map_name: "prontera",
      save_map: "save_map",
      save_x: 60,
      save_y: 70,
      view_range: 14,
      visible_players: MapSet.new(),
      stats: stats
    }

    %SessionState{
      game_state: game_state,
      connection_pid: self()
    }
  end

  defp build_recalculable_state(hp, action_state, progression_attrs \\ %{}) do
    state = build_state(hp, action_state, progression_attrs)

    stats = %{
      state.game_state.stats
      | base_stats: %BaseStats{
          str: 1,
          agi: 1,
          vit: 1,
          int: 1,
          dex: 1,
          luk: 1,
          pow: 0,
          sta: 0,
          wis: 0,
          spl: 0,
          con: 0,
          crt: 0
        },
        combat_stats: %CombatStats{},
        equipment: %Stats.Equipment{}
    }

    put_in(state.game_state.stats, stats)
  end
end
