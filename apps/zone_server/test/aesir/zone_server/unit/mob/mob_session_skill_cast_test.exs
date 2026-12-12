defmodule Aesir.ZoneServer.Unit.Mob.MobSessionSkillCastTest do
  @moduledoc """
  Verifies the mob cast phase: skill selection runs before melee on the AI
  tick, a cast_time > 0 row locks the mob in `casting` until `{:casting, :complete}`,
  a cast_time == 0 row executes instantly, and the per-skill delay is written
  to `skill_cooldowns` whether or not the effect landed.

  Also covers aborting a cast: `interrupt_cast/1` force-cancels one and reports
  what it cancelled (losing to a completion that already drained the mailbox),
  and every abort path tears the client's cast bar down with a `CastCancel`.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Net.CastCancel
  alias Aesir.Net.SkillCasting
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Mmo.MobSkill.Db, as: MobSkillDb
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor, as: MobSkillExecutor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 42

  defmodule BlockedSkill do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_mob_skill_block,
      no_dispel: false,
      no_clear_buff: false,
      blocked_skills: [19]
  end

  defmodule AllowedSkill do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_mob_skill_allow,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:prevents_skills],
      allow_skills: [19]
  end

  setup do
    Registry.register_module(BlockedSkill)
    Registry.register_module(AllowedSkill)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(StatusStorage, :has_status?, fn _unit_type, _unit_id, _status -> false end)

    stub(UnitRegistry, :get_unit, fn
      :player, @target_id -> {:ok, {PlayerState, living_player_state(), nil}}
      type, id -> call_original(UnitRegistry, :get_unit, [type, id])
    end)

    stub(SpatialIndex, :get_unit_position, fn _type, _id -> {:ok, {100, 100, "prontera"}} end)

    :ok
  end

  defp row(overrides \\ %{}) do
    base = %{
      skill: "MG_FIREBOLT",
      skill_id: 19,
      state: :attack,
      level: 3,
      rate: 10_000,
      cast_time: 50,
      delay: 5_000,
      cancelable: false,
      target: :target,
      condition: %{type: :always},
      emotion: nil
    }

    Map.merge(base, Map.new(overrides))
  end

  defp build_mob_state(overrides \\ %{}) do
    mob_data = %MobDefinition{
      id: 1001,
      aegis_name: "test_mob",
      name: "Test Mob",
      level: 25,
      hp: 1000,
      sp: 0,
      stats: %{str: 40, agi: 30, vit: 50, int: 20, dex: 35, luk: 15},
      atk: 50,
      matk: 60,
      def: 25,
      mdef: 10,
      attack_range: 1,
      skill_range: 10,
      chase_range: 12,
      walk_speed: 200,
      attack_delay: 1200,
      attack_motion: 500,
      client_attack_motion: 400,
      damage_motion: 300,
      element: {:neutral, 1},
      race: :formless,
      size: :medium,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class([:can_attack]),
      modes: [:can_attack]
    }

    spawn_ref = %MobSpawn{
      mob: 1001,
      amount: 1,
      respawn_time: 5000,
      spawn_area: %SpawnArea{x: 100, y: 100}
    }

    state =
      MobState.new(1, mob_data, spawn_ref, "prontera", 100, 100)
      |> MobState.set_target(@target_id)
      |> MobState.set_state(:berserk)

    struct(state, Map.new(overrides))
  end

  describe "deferred lifecycle" do
    test "new mobs start at epoch zero" do
      assert build_mob_state().deferred_epoch == 0
    end

    test "actual death advances the epoch exactly once" do
      stub(Coordinator, :mob_died, fn _map, _id, _attacker_id -> :ok end)
      state = build_mob_state(%{hp: 1})

      {:noreply, dead} = MobSession.handle_cast({:combat, {:apply_damage, 1, nil}}, state)
      assert dead.is_dead
      assert dead.deferred_epoch == 1

      assert {:noreply, ^dead} =
               MobSession.handle_cast({:combat, {:apply_damage, 1, nil}}, dead)
    end
  end

  describe "hard think skill selection" do
    for status <- [:sc_sleep, :sc_freeze, :sc_silence, :sc_stun] do
      test "#{status} blocks a selected timed cast" do
        mob_id = System.unique_integer([:positive])
        :ok = StatusStorage.apply_status(:mob, mob_id, unquote(status))
        on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, mob_id) end)

        stub(MobSkillDb, :rows_for, fn 1001 -> [row()] end)
        reject(&Combat.execute_magic_attack/3)

        state = build_mob_state(%{instance_id: mob_id}) |> MobState.set_target(nil)
        {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, state)

        assert updated.casting == nil
        assert updated.skill_cooldowns == %{}
      end
    end

    test "a target on another map refuses the cast start before the bar or the cooldown" do
      stub(SpatialIndex, :get_unit_position, fn :player, @target_id ->
        {:ok, {100, 100, "geffen"}}
      end)

      reject(&Broadcast.to_in_range/5)
      state = build_mob_state()

      assert {:rejected, ^state} = CastingHandler.begin_cast(state, row(), 0)
    end

    test "a ground cast pins the cell its target stood on when it started" do
      row = row(%{skill: "WZ_METEOR", skill_id: 83})

      assert {:ok, casting} = CastingHandler.begin_cast(build_mob_state(), row, 0)

      assert %{ground_target: {:ground, 100, 100, :target}, timer_ref: timer_ref} =
               casting.casting

      assert Process.cancel_timer(timer_ref)

      stub(SpatialIndex, :get_unit_position, fn :player, @target_id -> {:error, :not_found} end)
      assert MobSkillExecutor.resolve_target(casting, row) == {:ok, {:ground, 100, 100, :target}}
    end

    test "a narrow status deny blocks only its listed skill" do
      mob_id = System.unique_integer([:positive])
      :ok = StatusStorage.apply_status(:mob, mob_id, :sc_test_mob_skill_block)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, mob_id) end)
      state = build_mob_state(%{instance_id: mob_id})

      assert {:rejected, ^state} = CastingHandler.begin_cast(state, row(), 0)

      assert {:ok, allowed} = CastingHandler.begin_cast(state, row(%{skill_id: 20}), 0)
      assert %{row: %{skill_id: 20}, timer_ref: timer_ref} = allowed.casting
      assert Process.cancel_timer(timer_ref)
    end

    test "an allowlisted skill starts despite a broad skill blocker" do
      mob_id = System.unique_integer([:positive])
      :ok = StatusStorage.apply_status(:mob, mob_id, :sc_test_mob_skill_allow)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, mob_id) end)

      state = build_mob_state(%{instance_id: mob_id})
      assert {:ok, updated} = CastingHandler.begin_cast(state, row(), 0)

      assert %{row: %{skill_id: 19}, timer_ref: timer_ref} = updated.casting
      assert Process.cancel_timer(timer_ref)
    end

    test "a movement-only Stop permits an instant cast" do
      mob_id = System.unique_integer([:positive])
      :ok = StatusStorage.apply_status(:mob, mob_id, :sc_stop)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, mob_id) end)

      stub(MobSkillDb, :rows_for, fn 1001 -> [row(%{cast_time: 0})] end)

      stub(UnitRegistry, :get_unit, fn :player, @target_id ->
        {:ok, {nil, living_player_state(), nil}}
      end)

      expect(Combat, :execute_magic_attack, fn _caster, @target_id, _opts ->
        {:ok, {:player, @target_id}}
      end)

      {:noreply, updated} =
        MobSession.handle_cast(
          {:ai, {:hard, @target_id}},
          build_mob_state(%{instance_id: mob_id})
        )

      assert updated.casting == nil
      assert is_integer(updated.skill_cooldowns[19])
    end

    test "an intercepted melee swing still advances the attack cadence" do
      stub(MobSkillDb, :rows_for, fn 1001 -> [] end)

      stub(UnitRegistry, :get_unit, fn :player, @target_id ->
        {:ok, {nil, living_player_state(), nil}}
      end)

      stub(SpatialIndex, :get_unit_position, fn :player, @target_id ->
        {:ok, {100, 100, "prontera"}}
      end)

      stub(StatusInterpreter, :targetable?, fn :player, @target_id -> true end)
      stub(StatusInterpreter, :can_attack?, fn :mob, 1 -> true end)
      test_pid = self()

      expect(Combat, :execute_mob_attack, fn _state, {:player, @target_id} ->
        send(test_pid, :melee)
        :intercepted
      end)

      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, build_mob_state())

      assert_received :melee
      assert updated.last_attack_time != nil
    end

    test "a status applied during timed-cast preparation rejects the commit and falls back to melee" do
      stub(MobSkillDb, :rows_for, fn 1001 -> [row()] end)

      stub(UnitRegistry, :get_unit, fn :player, @target_id ->
        {:ok, {nil, living_player_state(), nil}}
      end)

      stub(SpatialIndex, :get_unit_position, fn :player, @target_id ->
        {:ok, {100, 100, "prontera"}}
      end)

      stub(StatusInterpreter, :targetable?, fn :player, @target_id -> true end)
      stub(StatusInterpreter, :can_attack?, fn :mob, 1 -> true end)

      expect(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillCasting{} ->
        :ok = StatusStorage.apply_status(:mob, 1, :sc_test_mob_skill_block)
      end)

      expect(Combat, :execute_mob_attack, fn _state, {:player, @target_id} -> :ok end)
      reject(&Combat.execute_magic_attack/3)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, 1) end)

      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, build_mob_state())

      assert updated.casting == nil
      assert updated.last_attack_time != nil
    end

    test "a status applied during instant-cast preparation prevents execution" do
      expect(Broadcast, :to_in_range, fn _map, _x, _y, _range, %SkillCasting{} ->
        :ok = StatusStorage.apply_status(:mob, 1, :sc_test_mob_skill_block)
      end)

      reject(&Combat.execute_magic_attack/3)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, 1) end)

      assert {:rejected, unchanged} =
               CastingHandler.begin_cast(build_mob_state(), row(%{cast_time: 0}), 0)

      assert unchanged.skill_cooldowns == %{}
    end

    test "a selectable cast_time > 0 row starts a cast instead of melee" do
      row = row()
      stub(MobSkillDb, :rows_for, fn 1001 -> [row] end)
      reject(&Combat.execute_mob_attack/2)
      reject(&Combat.execute_magic_attack/3)
      test_pid = self()

      expect(Broadcast, :to_in_range, fn "prontera", 100, 100, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, build_mob_state())

      assert %{row: ^row, complete_at: complete_at} = updated.casting
      assert is_integer(complete_at)
      assert updated.skill_cooldowns == %{}

      assert_received {:packet, %SkillCasting{src_id: 1, skill_id: 19, cast_time: 50}}
      assert_receive {:casting, :complete}, 500
    end

    test "a cast_time == 0 row executes immediately and sets the cooldown" do
      stub(MobSkillDb, :rows_for, fn 1001 -> [row(%{cast_time: 0})] end)

      stub(UnitRegistry, :get_unit, fn :player, @target_id ->
        {:ok, {nil, living_player_state(), nil}}
      end)

      reject(&Combat.execute_mob_attack/2)

      expect(Combat, :execute_magic_attack, fn _caster, @target_id, opts ->
        assert opts[:skill_id] == 19
        assert opts[:element] == :fire
        {:ok, {:player, @target_id}}
      end)

      before = System.system_time(:millisecond)
      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, build_mob_state())

      assert updated.casting == nil
      assert updated.skill_cooldowns[19] >= before + 5_000
      refute_received {:casting, :complete}
    end

    test "a nil selection falls through to the normal melee AI" do
      stub(MobSkillDb, :rows_for, fn 1001 -> [] end)

      stub(UnitRegistry, :get_unit, fn :player, @target_id ->
        {:ok, {nil, living_player_state(), nil}}
      end)

      stub(SpatialIndex, :get_unit_position, fn :player, @target_id ->
        {:ok, {100, 100, "prontera"}}
      end)

      stub(StatusInterpreter, :targetable?, fn :player, @target_id -> true end)
      stub(StatusInterpreter, :can_attack?, fn :mob, 1 -> true end)
      test_pid = self()

      expect(Combat, :execute_mob_attack, fn _state, {:player, @target_id} ->
        send(test_pid, :melee)
        :ok
      end)

      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, build_mob_state())

      assert updated.casting == nil
      assert_received :melee
    end

    test "while casting, the tick neither melees nor re-selects" do
      state = build_mob_state() |> MobState.set_casting(%{row: row(), complete_at: 0})
      reject(&MobSkillDb.rows_for/1)
      reject(&Combat.execute_mob_attack/2)
      reject(&Combat.execute_magic_attack/3)

      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, state)

      assert updated.casting == state.casting
      assert updated.skill_state == state.skill_state
    end
  end

  describe "{:casting, :complete}" do
    test "executes the skill, writes the cooldown, clears casting and reschedules" do
      row = row()
      state = build_mob_state() |> MobState.set_casting(%{row: row, complete_at: 0})
      stub_living_target()

      expect(Combat, :execute_magic_attack, fn _caster, @target_id, opts ->
        assert opts[:skill_id] == 19
        assert opts[:element] == :fire
        {:ok, {:player, @target_id}}
      end)

      before = System.system_time(:millisecond)
      {:noreply, updated} = MobSession.handle_info({:casting, :complete}, state)

      assert updated.casting == nil
      assert updated.skill_cooldowns[19] >= before + 5_000
    end

    test "an invalidated target aborts cleanly but still sets the cooldown" do
      state =
        build_mob_state()
        |> MobState.set_target(nil)
        |> MobState.set_casting(%{row: row(), complete_at: 0})

      reject(&Combat.execute_magic_attack/3)

      before = System.system_time(:millisecond)
      {:noreply, updated} = MobSession.handle_info({:casting, :complete}, state)

      assert updated.casting == nil
      assert updated.skill_cooldowns[19] >= before + 5_000
    end

    test "a dead mob ignores cast completion" do
      state =
        build_mob_state(%{is_dead: true})
        |> MobState.set_casting(%{row: row(), complete_at: 0})

      reject(&Combat.execute_magic_attack/3)

      {:noreply, updated} = MobSession.handle_info({:casting, :complete}, state)

      assert updated.skill_cooldowns == %{}
    end

    test "a frozen mob aborts at {:casting, :complete} without executing" do
      state = build_mob_state() |> MobState.set_casting(%{row: row(), complete_at: 0})
      stub_living_target()
      :ok = StatusStorage.apply_status(:mob, 1, :sc_freeze)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, 1) end)
      reject(&Combat.execute_magic_attack/3)

      {:noreply, updated} = MobSession.handle_info({:casting, :complete}, state)

      assert updated.casting == nil
      assert is_integer(updated.skill_cooldowns[19])
    end

    test "a silenced mob completes its cast and sets the delay" do
      state = build_mob_state() |> MobState.set_casting(%{row: row(), complete_at: 0})
      stub_living_target()
      :ok = StatusStorage.apply_status(:mob, 1, :sc_silence)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, 1) end)

      expect(Combat, :execute_magic_attack, fn _caster, @target_id, _opts ->
        {:ok, {:player, @target_id}}
      end)

      before = System.system_time(:millisecond)
      {:noreply, updated} = MobSession.handle_info({:casting, :complete}, state)

      assert updated.casting == nil
      assert updated.skill_cooldowns[19] >= before + 5_000
    end
  end

  describe "interrupt_cast/1" do
    test "force-cancels an in-flight cast and reports the interrupted skill" do
      # The base row is `cancelable: false`: the interrupt is unconditional, per
      # rAthena's forced cast cancel.
      state =
        build_mob_state()
        |> MobState.set_casting(%{row: row(), complete_at: 0})

      {:reply, reply, updated} = MobSession.handle_call({:casting, :interrupt}, self(), state)

      assert reply == {:ok, %{skill: "MG_FIREBOLT", skill_id: 19, level: 3}}
      assert updated.casting == nil
    end

    test "broadcasts a cast cancel, cancels the timer and still writes the delay cooldown" do
      ref = Process.send_after(self(), {:casting, :complete}, 10_000)

      state =
        build_mob_state()
        |> MobState.set_casting(%{row: row(), complete_at: 0, timer_ref: ref})

      test_pid = self()

      expect(Broadcast, :to_in_range, fn "prontera", 100, 100, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      before = System.system_time(:millisecond)
      {:reply, {:ok, _}, updated} = MobSession.handle_call({:casting, :interrupt}, self(), state)

      assert updated.casting == nil
      assert updated.skill_cooldowns[19] >= before + 5_000
      assert_received {:packet, %CastCancel{gid: 1}}
      assert Process.cancel_timer(ref) == false
    end

    test "an idle mob reports :not_casting" do
      state = build_mob_state()

      {:reply, reply, updated} = MobSession.handle_call({:casting, :interrupt}, self(), state)

      assert reply == {:error, :not_casting}
      assert updated == state
    end

    test "a dead mob mid-cast reports :not_casting and keeps its cast untouched" do
      # handle_death/2 leaves `casting` set and the process lives on until
      # :terminate, so without the is_dead guard a corpse would bill a live cast.
      state =
        build_mob_state(%{is_dead: true})
        |> MobState.set_casting(%{row: row(), complete_at: 0})

      {:reply, reply, updated} = MobSession.handle_call({:casting, :interrupt}, self(), state)

      assert reply == {:error, :not_casting}
      assert updated.skill_cooldowns == %{}
    end
  end

  describe "damage cast interruption" do
    defp casting_mob(cancelable) do
      ref = Process.send_after(self(), {:casting, :complete}, 10_000)

      build_mob_state()
      |> MobState.set_casting(%{row: row(cancelable: cancelable), complete_at: 0, timer_ref: ref})
    end

    test "active damage cancels a cancelable cast, writes the delay and starts the attack delay" do
      test_pid = self()

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      before = System.system_time(:millisecond)

      {:noreply, updated} =
        MobSession.handle_cast({:combat, {:apply_damage, 10, nil, %{}}}, casting_mob(true))

      assert updated.casting == nil
      assert updated.skill_cooldowns[19] >= before + 5_000
      assert updated.last_attack_time >= before
      assert_received {:packet, %CastCancel{gid: 1}}
    end

    test "a non-cancelable cast, and passive loss on a cancelable one, keep running" do
      {:noreply, kept} =
        MobSession.handle_cast({:combat, {:apply_damage, 10, nil, %{}}}, casting_mob(false))

      assert kept.casting

      {:noreply, passive} =
        MobSession.handle_cast(
          {:combat, {:apply_damage, 10, nil, %{status_tick?: true}}},
          casting_mob(true)
        )

      assert passive.casting
    end

    test "a provoke cuts short a cancelable cast; a non-cancelable cast runs on" do
      provoker = {:player, @target_id}

      {:noreply, provoked} =
        MobSession.handle_cast({:ai, {:provoke, provoker}}, casting_mob(true))

      assert provoked.casting == nil
      assert provoked.provoke_flag == provoker

      {:noreply, kept} = MobSession.handle_cast({:ai, {:provoke, provoker}}, casting_mob(false))

      assert kept.casting
    end

    test "an instant cast starts the attack delay" do
      stub(MobSkillDb, :rows_for, fn 1001 -> [row(%{cast_time: 0})] end)

      stub(UnitRegistry, :get_unit, fn :player, @target_id ->
        {:ok, {nil, living_player_state(), nil}}
      end)

      stub(Combat, :execute_magic_attack, fn _caster, @target_id, _opts ->
        {:ok, {:player, @target_id}}
      end)

      before = System.system_time(:millisecond)
      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, build_mob_state())

      assert updated.last_attack_time >= before
    end

    test "a resting mob skips its hard think" do
      reject(&MobSkillDb.rows_for/1)
      reject(&Combat.execute_mob_attack/2)

      resting = %{build_mob_state() | next_think_at: System.system_time(:millisecond) + 300}
      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, resting)

      assert updated.next_think_at == resting.next_think_at
    end

    test "a cast's end starts the attack delay" do
      state = build_mob_state() |> MobState.set_casting(%{row: row(), complete_at: 0})
      stub_living_target()

      stub(Combat, :execute_magic_attack, fn _caster, @target_id, _opts ->
        {:ok, {:player, @target_id}}
      end)

      before = System.system_time(:millisecond)
      {:noreply, updated} = MobSession.handle_info({:casting, :complete}, state)

      assert updated.last_attack_time >= before
      assert updated.next_think_at >= before + MobState.get_attack_motion(state)
    end
  end

  describe "interrupt_cast/1 against a live mob process" do
    # The mailbox ordering these assert can only be observed through a real
    # process. The mob is dormant so no AI tick can re-select mid-test, and its
    # target is cleared so a completing cast resolves no target and executes
    # nothing.
    setup do
      state = build_mob_state() |> MobState.set_target(nil)
      {:ok, pid} = MobSession.start_link(%{state: state, awake: false})
      %{pid: pid}
    end

    defp arm_cast(pid, casting) do
      :sys.replace_state(pid, &MobState.set_casting(&1, casting))
    end

    test "a cast that completed first yields :not_casting", %{pid: pid} do
      arm_cast(pid, %{row: row(), complete_at: 0, timer_ref: nil})

      # Enqueued ahead of the call, exactly as the fired timer would be: the mob
      # drains {:casting, :complete} first, so the call must find no cast rather than
      # bill one that already went off.
      send(pid, {:casting, :complete})

      assert MobSession.interrupt_cast(pid) == {:error, :not_casting}
    end

    test "an interrupt that lands first wins and the completion never fires", %{pid: pid} do
      timer_ref = Process.send_after(pid, {:casting, :complete}, 30_000)
      arm_cast(pid, %{row: row(), complete_at: 0, timer_ref: timer_ref})

      assert {:ok, %{skill: "MG_FIREBOLT", skill_id: 19, level: 3}} =
               MobSession.interrupt_cast(pid)

      assert MobSession.get_state(pid).casting == nil
      assert Process.read_timer(timer_ref) == false
    end
  end

  describe "status-based cast interruption" do
    for status <- [:sc_silence, :sc_stun, :sc_sleep, :sc_freeze] do
      test "#{status} landing mid-cast leaves the cast and its timer running" do
        ref = Process.send_after(self(), {:casting, :complete}, 10_000)

        state =
          build_mob_state()
          |> MobState.set_casting(%{row: row(), complete_at: 0, timer_ref: ref})

        :ok = StatusStorage.apply_status(:mob, 1, unquote(status))
        on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, 1) end)
        reject(&Broadcast.to_in_range/5)

        {:noreply, updated} =
          MobSession.handle_cast({:casting, {:status_changed, unquote(status), :apply}}, state)

        assert updated.casting == state.casting
        assert is_integer(Process.read_timer(ref))
        Process.cancel_timer(ref)
      end
    end

    test "a status_changed for an unrelated status leaves the cast running" do
      ref = Process.send_after(self(), {:casting, :complete}, 10_000)

      state =
        build_mob_state()
        |> MobState.set_casting(%{row: row(), complete_at: 0, timer_ref: ref})

      {:noreply, updated} =
        MobSession.handle_cast({:casting, {:status_changed, :sc_poison, :tick}}, state)

      assert updated.casting == state.casting
      Process.cancel_timer(ref)
    end

    test "a status_changed on a non-casting mob is a no-op" do
      state = build_mob_state()

      {:noreply, updated} =
        MobSession.handle_cast({:casting, {:status_changed, :sc_stun, :apply}}, state)

      assert updated.casting == nil
    end

    test "a hard think on a generically blocked mid-cast mob leaves the cast running" do
      ref = Process.send_after(self(), {:casting, :complete}, 10_000)

      state =
        build_mob_state()
        |> MobState.set_casting(%{row: row(), complete_at: 0, timer_ref: ref})

      :ok = StatusStorage.apply_status(:mob, 1, :sc_test_mob_skill_block)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, 1) end)

      reject(&Combat.execute_magic_attack/3)

      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, state)

      assert updated.casting == state.casting
      assert is_integer(Process.read_timer(ref))
      Process.cancel_timer(ref)
    end

    test "a silenced mob does not begin a new cast on its ai tick" do
      stub(MobSkillDb, :rows_for, fn 1001 -> [row()] end)

      stub(UnitRegistry, :get_unit, fn :player, @target_id ->
        {:ok, {nil, living_player_state(), nil}}
      end)

      :ok = StatusStorage.apply_status(:mob, 1, :sc_silence)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, 1) end)

      stub(SpatialIndex, :get_unit_position, fn :player, @target_id ->
        {:ok, {100, 100, "prontera"}}
      end)

      stub(StatusInterpreter, :targetable?, fn :player, @target_id -> true end)
      stub(StatusInterpreter, :can_attack?, fn :mob, 1 -> true end)
      reject(&Combat.execute_magic_attack/3)
      test_pid = self()

      expect(Combat, :execute_mob_attack, fn _state, {:player, @target_id} ->
        send(test_pid, :melee)
        :ok
      end)

      {:noreply, updated} = MobSession.handle_cast({:ai, {:hard, @target_id}}, build_mob_state())

      assert updated.casting == nil
      assert_received :melee
    end
  end

  defp stub_living_target do
    stub(UnitRegistry, :get_unit, fn
      :player, @target_id -> {:ok, {nil, living_player_state(), nil}}
      :mob, _id -> {:error, :not_found}
    end)
  end

  defp living_player_state do
    build(:player_state, character_id: @target_id, map_name: "prontera")
  end
end
