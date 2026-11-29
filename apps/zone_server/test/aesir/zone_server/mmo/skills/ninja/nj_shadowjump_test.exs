defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjShadowjumpTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: UnitManager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage, as: UnitStorage
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjShadowjump
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Pet.PetState
  alias Aesir.ZoneServer.Unit.Pet.Runtime, as: PetRuntime
  alias Aesir.ZoneServer.Unit.Pet.StateCommit, as: PetStateCommit
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @map "shadowjump"

  # A cliff column at x = 11 leaves every cell east of it in sight of the
  # caster but unreachable on foot.
  setup do
    map =
      Enum.reduce(
        0..29,
        MapData.new(@map, 30, 30),
        &MapData.set_cell(&2, 11, &1, GatType.cliff())
      )
      |> MapData.set_cell(13, 12, GatType.wall())

    :ets.insert(EtsTable.table_for(:map_cache), {@map, map})

    base =
      PlayerState.new(
        Aesir.Factory.build(:character,
          id: System.unique_integer([:positive]),
          last_map: @map,
          last_x: 10,
          last_y: 10
        )
      )

    stats =
      base.stats
      |> put_in([Access.key!(:current_state), Access.key!(:sp)], 30)
      |> put_in([Access.key!(:progression), Access.key!(:learned_skills)], %{529 => 1})

    {:ok, caster: %{base | stats: stats}}
  end

  defp hide(%{character_id: id} = caster) do
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, caster, self())
    :ok = StatusStorage.apply_status(:player, id, :sc_hiding, duration: 60_000)
  end

  defp hidden?(%{character_id: id}), do: StatusStorage.has_status?(:player, id, :sc_hiding)

  test "without Hiding the cast is refused at its start and spends nothing", %{caster: caster} do
    assert {:error, :hiding_required} = Interpreter.cast(caster, 529, 1, {:ground, 13, 10})
  end

  test "a wall cell pays 10 SP and ends Hiding without moving", %{caster: caster} do
    hide(caster)

    assert {:ok, refused} = Interpreter.cast(caster, 529, 1, {:ground, 13, 12})

    assert refused.stats.current_state.sp == 20
    assert refused.pending_forced_movement == nil
    assert {refused.x, refused.y} == {10, 10}
    refute hidden?(caster)
  end

  test "a castle outside the siege pays and ends Hiding without moving", %{caster: caster} do
    :ok = MapFlags.set_runtime(@map, :gvg_castle, true)
    hide(caster)

    assert {:ok, refused} = Interpreter.cast(caster, 529, 1, {:ground, 13, 10})

    assert refused.stats.current_state.sp == 20
    assert refused.pending_forced_movement == nil
    refute hidden?(caster)
  end

  describe "through the session" do
    setup do
      stub(Calculator, :calculate_stats, fn stats, _id, _equipped -> stats end)
      stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)
      stub(StatusSync, :send_stat_updates, fn _connection, _stats -> :ok end)
      stub(StatusSync, :send_param, fn _connection, _param, _value -> :ok end)
      stub(Broadcast, :to_player, fn _id, _packet -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet, _opts -> :ok end)

      manager =
        start_supervised!({UnitManager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

      Process.put({UnitManager, :server}, manager)
      :ok
    end

    test "a hidden leap into an ally's Pneuma lands without it, ends Hiding and slides a pet", %{
      caster: caster
    } do
      :ok =
        UnitStorage.insert(
          build(:skill_unit_group,
            skill_id: 25,
            skill_name: :al_pneuma,
            level: 1,
            caster_id: 1,
            caster_type: :player,
            map_name: @map,
            center: {13, 10},
            cells: Layout.square({13, 10}, 1),
            interval: 1_000,
            state: %{}
          )
        )

      hide(caster)
      :ok = SpatialIndex.add_unit(:player, caster.character_id, 10, 10, @map)

      {:ok, session} =
        PetStateCommit.spawn(
          %SessionState{connection_pid: self(), game_state: caster, pet_runtime: %PetRuntime{}},
          pet(caster.character_id, 9, 10)
        )

      seen = PlayerState.new(Aesir.Factory.build(:character, id: caster.character_id + 1))
      seen = %{seen | map_name: @map, x: 15, y: 10}
      :ok = UnitRegistry.register_unit(:player, seen.character_id, PlayerState, seen, self())
      :ok = SpatialIndex.add_unit(:player, seen.character_id, 15, 10, @map)

      assert {:noreply, %{game_state: leapt} = leapt_session} =
               SkillHandler.handle_use_skill_ground(session, 529, 1, 13, 10)

      Movement.set_position(:player, seen.character_id, %{seen | x: 12}, @map)

      assert {leapt.x, leapt.y} == {13, 10}
      refute hidden?(caster)
      refute StatusStorage.has_status?(:player, caster.character_id, :sc_pneuma)
      assert StatusStorage.has_status?(:player, seen.character_id, :sc_pneuma)
      assert %PetState{x: 13, y: 10} = leapt_session.pet
    end

    test "a landing warp still ends Hiding", %{caster: caster} do
      warp =
        struct!(Warp,
          id: "shadowjump_warp",
          map: @map,
          to_map: @map,
          x: 13,
          y: 10,
          to_x: 20,
          to_y: 20,
          trigger_on_hidden: true
        )

      stub(Warps, :for_map, fn @map -> {:ok, [warp]} end)
      hide(caster)
      :ok = SpatialIndex.add_unit(:player, caster.character_id, 10, 10, @map)
      session = %SessionState{connection_pid: self(), game_state: caster}

      assert {:noreply, %{game_state: warped}} =
               SkillHandler.handle_use_skill_ground(session, 529, 1, 13, 10)

      assert {warped.x, warped.y} == {20, 20}
      refute hidden?(caster)
    end

    test "a hidden monster lands still hidden within its cast, then ends Hiding" do
      mob = hidden_mob(10, 10)

      stub(Movement, :set_position, fn type, id, state, map_name ->
        send(
          self(),
          {:landed, {state.x, state.y}, StatusStorage.has_status?(type, id, :sc_hiding)}
        )

        call_original(Movement, :set_position, [type, id, state, map_name])
      end)

      assert {:ok, landed} =
               NjShadowjump.cast(mob, {:ground, 13, 10}, 1, NjShadowjump.definition())

      assert {landed.x, landed.y, landed.dir} == {13, 10, 6}
      assert_received {:landed, {13, 10}, true}
      assert SpatialIndex.get_unit_position(:mob, mob.instance_id) == {:ok, {13, 10, @map}}
      refute StatusStorage.has_status?(:mob, mob.instance_id, :sc_hiding)
    end

    test "a completed monster cast retains its landing and facing in every position view", %{
      caster: player
    } do
      target = %{player | x: 13, y: 10}
      :ok = UnitRegistry.register_unit(:player, target.character_id, PlayerState, target, self())
      :ok = SpatialIndex.add_unit(:player, target.character_id, 13, 10, @map)
      mob = hidden_mob(10, 10)
      row = build(:mob_skill_row, skill_id: 529, skill: "NJ_SHADOWJUMP", cast_time: 100)

      casting = %{
        mob
        | target_ref: {:player, target.character_id},
          casting: %{row: row, unit_target: nil}
      }

      assert {:noreply, settled} = MobSession.handle_info({:casting, :complete}, casting)

      refute StatusStorage.has_status?(:mob, mob.instance_id, :sc_hiding)
      assert SpatialIndex.get_unit_position(:mob, mob.instance_id) == {:ok, {13, 10, @map}}
      assert {:ok, {MobState, snapshot, _pid}} = UnitRegistry.get_unit(:mob, mob.instance_id)
      assert {settled.x, settled.y, settled.dir} == {13, 10, 6}
      assert {snapshot.x, snapshot.y, snapshot.dir} == {13, 10, 6}
    end

    test "an unhidden monster's leap drops its standing attack without losing its AI target", %{
      caster: player
    } do
      target = {:player, player.character_id}
      :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
      :ok = SpatialIndex.add_unit(:player, player.character_id, 10, 10, @map)

      mob =
        build(:mob_state,
          map_name: @map,
          x: 8,
          y: 10,
          target_ref: target,
          attack_target: target,
          attack_timer_at: 123
        )

      :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, mob.instance_id, 8, 10, @map)
      row = build(:mob_skill_row, skill_id: 529, skill: "NJ_SHADOWJUMP")
      assert UnitRegistry.target_count(target) == 1

      assert {:ok, settled} =
               CastingHandler.begin_cast(mob, row, System.system_time(:millisecond))

      assert {settled.x, settled.y} == {10, 10}
      assert settled.target_ref == target
      assert {settled.attack_target, settled.attack_timer_at} == {nil, nil}
      assert UnitRegistry.target_count(target) == 0
    end

    test "a warp that reaches a monster during its leap moves it after the landing" do
      mob = hidden_mob(10, 10)
      GenServer.cast(self(), {:movement, {:warp, @map, 10, 10}})

      assert {:ok, landed} =
               NjShadowjump.cast(mob, {:ground, 13, 10}, 1, NjShadowjump.definition())

      settled = drain_mob_mailbox(landed)

      assert {settled.x, settled.y} == {10, 10}
      assert SpatialIndex.get_unit_position(:mob, mob.instance_id) == {:ok, {10, 10, @map}}
    end
  end

  defp hidden_mob(x, y) do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, map_name: @map, x: x, y: y, instance_id: id)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
    :ok = StatusStorage.apply_status(:mob, id, :sc_hiding, duration: 60_000)
    mob
  end

  # Routes every message already in the mob session's mailbox through its
  # callbacks, in order, as the session would.
  defp drain_mob_mailbox(state) do
    receive do
      {:"$gen_cast", request} ->
        {:noreply, state} = MobSession.handle_cast(request, state)
        drain_mob_mailbox(state)

      {:skill, _effect} = info ->
        {:noreply, state} = MobSession.handle_info(info, state)
        drain_mob_mailbox(state)
    after
      0 -> state
    end
  end

  defp pet(owner_id, x, y) do
    %PetState{
      pet_id: owner_id,
      owner_char_id: owner_id,
      owner_account_id: 1,
      class_id: 1_002,
      mob_db_id: 1_002,
      name: "Poring",
      level: 5,
      egg_id: 9_001,
      intimate: 250,
      hungry: 80,
      map_name: @map,
      x: x,
      y: y
    }
  end
end
