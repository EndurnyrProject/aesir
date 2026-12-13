defmodule Aesir.ZoneServer.Unit.Homunculus.AiRuntimeTest do
  use Aesir.DataCase, async: false

  import Aesir.TestEtsSetup
  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.Homunculus
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.CastCancel
  alias Aesir.Net.HomunculusPrivateState
  alias Aesir.Net.ItemRemoved
  alias Aesir.Repo
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Homunculus.Ai.Config
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Clock
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.AiHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.HungerHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.Persistence
  alias Aesir.ZoneServer.Unit.Inventory.Persistence, as: InventoryPersistence
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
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

  @map "hom_ai_runtime_map"

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 50, 50)})
    :ok
  end

  test "a matching movement tick advances one cell and a stale reference is inert" do
    session = active_session()
    moving = MovementHandler.move_to(session, {4, 2})
    ref = moving.homunculus_runtime.movement_timer_ref

    assert is_reference(ref)
    assert moving.homunculus.movement_state == :moving

    stale = MovementHandler.tick(make_ref(), moving)
    assert stale.homunculus.x == 2
    assert stale.homunculus_runtime.movement_timer_ref == ref

    advanced = MovementHandler.tick(ref, moving)
    assert advanced.homunculus.x == 3
    assert advanced.homunculus.y == 2
  end

  test "redirecting a walk keeps its pending step and timer until the cell lands" do
    moving = active_session() |> MovementHandler.move_to({6, 2})
    ref = moving.homunculus_runtime.movement_timer_ref
    redirected = MovementHandler.move_to(moving, {2, 6})

    assert redirected.homunculus_runtime.movement_timer_ref == ref
    assert hd(redirected.homunculus_runtime.movement_path) == {3, 2}

    landed = MovementHandler.tick(ref, redirected)
    assert {landed.homunculus.x, landed.homunculus.y} == {3, 2}
    assert List.last(landed.homunculus_runtime.movement_path) == {2, 6}
    refute landed.homunculus_runtime.movement_timer_ref == ref
  end

  test "a hit stop leaves a Homunculus early in its step on its cell" do
    moving = active_session() |> MovementHandler.move_to({6, 2})

    stopped = MovementHandler.hit_stop(moving)

    assert {stopped.homunculus.x, stopped.homunculus.y} == {2, 2}
    assert stopped.homunculus.movement_state == :standing
    assert stopped.homunculus_runtime.movement_timer_ref == nil
  end

  test "a hit stop lets a Homunculus at least half through its step finish it" do
    moving = active_session() |> MovementHandler.move_to({6, 2})
    {_due_at, duration} = moving.homunculus_runtime.movement_step
    runtime = %{moving.homunculus_runtime | movement_step: {Clock.now_ms() - 1_000, duration}}

    stopped = MovementHandler.hit_stop(%{moving | homunculus_runtime: runtime})

    assert {stopped.homunculus.x, stopped.homunculus.y} == {3, 2}
    assert stopped.homunculus.movement_state == :standing
    assert stopped.homunculus_runtime.movement_timer_ref == nil
  end

  test "a push a wall keeps on its cell stops a walking Homunculus, keeping its target" do
    walking = active_session() |> MovementHandler.move_to({6, 2})
    moving = %{walking | homunculus: %{walking.homunculus | target: {:mob, 5}}}

    stopped = MovementHandler.knockback(moving, 700, 2, 2, @map, 2, 2)

    assert {stopped.homunculus.x, stopped.homunculus.y} == {2, 2}
    assert stopped.homunculus.movement_state == :standing
    assert stopped.homunculus.target == {:mob, 5}
    assert stopped.homunculus_runtime.movement_timer_ref == nil
  end

  test "a forced stop leaves the owner's walking Homunculus on its cell, keeping its target" do
    walking = active_session() |> MovementHandler.move_to({6, 2})
    moving = %{walking | homunculus: %{walking.homunculus | target: {:mob, 5}}}

    assert {:noreply, ^moving} =
             PlayerSession.handle_cast({:homunculus, {:force_stop, 701}}, moving)

    {:noreply, stopped} = PlayerSession.handle_cast({:homunculus, {:force_stop, 700}}, moving)

    assert {stopped.homunculus.x, stopped.homunculus.y} == {2, 2}
    assert stopped.homunculus.movement_state == :standing
    assert stopped.homunculus.target == {:mob, 5}
    assert stopped.homunculus_runtime.movement_timer_ref == nil
  end

  test "a forced stop re-publishes a standing Homunculus without ending its attack" do
    attacking = %{homunculus() | action_state: :attacking, target: {:mob, 5}}
    session = active_session(homunculus: attacking)

    assert {:noreply, ^session} =
             PlayerSession.handle_cast({:homunculus, {:force_stop, 700}}, session)

    assert Movement.drain_dirty(@map) == [{:homunculus, 700, 0}]
  end

  test "displacement commits only for the exact living Homunculus endpoint" do
    moving = active_session() |> MovementHandler.move_to({4, 2})

    displaced = MovementHandler.displace(moving, 700, 2, 2, @map, 3, 2)

    assert {displaced.homunculus.x, displaced.homunculus.y} == {3, 2}
    assert {displaced.game_state.x, displaced.game_state.y} == {2, 2}
    assert displaced.homunculus.action_state == :idle
    assert displaced.homunculus.movement_state == :standing
    assert displaced.homunculus_runtime.movement_path == []
    assert displaced.homunculus_runtime.movement_timer_ref == nil
    assert {:ok, {3, 2, @map}} = SpatialIndex.get_unit_position(:homunculus, 700)

    assert MovementHandler.displace(displaced, 700, 2, 2, @map, 4, 2) == displaced
    assert MovementHandler.displace(displaced, 701, 3, 2, @map, 4, 2) == displaced

    dead = %{displaced | homunculus: %{displaced.homunculus | hp: 0}}
    assert MovementHandler.displace(dead, 700, 3, 2, @map, 4, 2) == dead
  end

  test "a blocked first step repaths or stops without crossing the blocker" do
    moving = active_session() |> MovementHandler.move_to({6, 2})
    ref = moving.homunculus_runtime.movement_timer_ref

    for {dx, dy} <- [{0, -1}, {-1, 0}, {1, 0}, {0, 1}, {-1, -1}, {1, -1}, {-1, 1}, {1, 1}] do
      :ok =
        Cell.put(@map, 2 + dx, 2 + dy, :test_barrier, abs(dx * 10 + dy) + 20,
          blocks_movement: true
        )
    end

    stopped = MovementHandler.tick(ref, moving)

    assert {stopped.homunculus.x, stopped.homunculus.y} == {2, 2}
    assert stopped.homunculus.action_state == :idle
    assert stopped.homunculus_runtime.movement_path == []
    assert stopped.homunculus_runtime.movement_timer_ref == nil
  end

  test "a disappearing typed chase target clears path and target on its next tick" do
    register_mob(910, 8, 2)
    chasing = MovementHandler.chase(active_session(), {:mob, 910})
    ref = chasing.homunculus_runtime.movement_timer_ref

    assert chasing.homunculus.target == {:mob, 910}
    assert is_reference(ref)

    UnitRegistry.unregister_unit(:mob, 910)
    SpatialIndex.remove_unit(:mob, 910)

    stopped = MovementHandler.tick(ref, chasing)
    assert stopped.homunculus.target == nil
    assert stopped.homunculus_runtime.movement_path == []
    assert stopped.homunculus_runtime.movement_timer_ref == nil
  end

  test "a chase toward a monster the owner's group may not attack never starts" do
    register_mob(910, 8, 2)
    session = active_session()
    owner_id = session.game_state.character_id
    :ok = UnitRegistry.put_combat_flags(owner_id, self(), MapSet.new([:pvm]))

    refused = MovementHandler.chase(session, {:mob, 910})

    assert refused.homunculus.target == nil
    assert refused.homunculus_runtime.movement_path == []
    assert refused.homunculus_runtime.movement_timer_ref == nil

    :ok = UnitRegistry.put_combat_flags(owner_id, self(), MapSet.new())
    assert MovementHandler.chase(session, {:mob, 910}).homunculus.target == {:mob, 910}
  end

  test "standby cancels movement and clears casting and target state" do
    session = active_session()
    moving = MovementHandler.move_to(session, {6, 2})
    standing = MovementHandler.standby(moving)

    assert standing.homunculus.standby?
    assert standing.homunculus.action_state == :idle
    assert standing.homunculus.movement_state == :standing
    assert standing.homunculus.target == nil
    assert standing.homunculus_runtime.movement_path == []
    assert standing.homunculus_runtime.movement_timer_ref == nil
  end

  test "separation timeout is singleton, stale-safe, and revalidates before relocation" do
    session = active_session(homunculus: %{homunculus() | x: 30, y: 30})
    armed = MovementHandler.sync_separation(session)
    ref = armed.homunculus_runtime.separation_timer_ref

    assert is_reference(ref)
    assert MovementHandler.sync_separation(armed).homunculus_runtime.separation_timer_ref == ref
    assert MovementHandler.separation_timeout(make_ref(), armed).homunculus.x == 30

    reunited = %{armed | homunculus: %{armed.homunculus | x: 3, y: 2}}
    unchanged = MovementHandler.separation_timeout(ref, reunited)
    assert {unchanged.homunculus.x, unchanged.homunculus.y} == {3, 2}

    relocated = MovementHandler.separation_timeout(ref, armed)
    assert {relocated.homunculus.x, relocated.homunculus.y} == {2, 1}
    assert relocated.homunculus_runtime.separation_timer_ref == nil
  end

  test "a separated Homunculus returns to its owner as a warp, not a step" do
    session = active_session(homunculus: %{homunculus() | x: 30, y: 30})
    armed = MovementHandler.sync_separation(session)
    ref = armed.homunculus_runtime.separation_timer_ref
    test_pid = self()

    reject(&Movement.set_position/4)

    expect(Movement, :warp_position, fn :homunculus, 700, warped, @map ->
      send(test_pid, {:warped, warped.x, warped.y})
      Mimic.call_original(Movement, :warp_position, [:homunculus, 700, warped, @map])
    end)

    relocated = MovementHandler.separation_timeout(ref, armed)

    assert {relocated.homunculus.x, relocated.homunculus.y} == {2, 1}
    assert_received {:warped, 2, 1}
    assert {:ok, {2, 1, @map}} = SpatialIndex.get_unit_position(:homunculus, 700)
  end

  test "a confused Homunculus walks to a random cell as far as the requested one" do
    session = active_session()
    :ok = StatusStorage.apply_status(:homunculus, 700, :sc_confusion, duration: 60_000)

    # (2, 7) is straight south of (2, 2): no diagonal candidate keeps x at 2.
    moving = MovementHandler.move_to(session, {2, 7})

    candidates =
      for {dx, dy} <- [{-1, 1}, {-1, -1}, {1, -1}, {1, 1}], s <- 1..5 do
        {2 + s * dx, 2 + trunc(:math.sqrt(25 - s * s)) * dy}
      end

    assert List.last(moving.homunculus_runtime.movement_path) in candidates
  end

  test "entering a map copies the owner's current walk speed onto the Homunculus" do
    session = active_session()
    session = %{session | game_state: %{session.game_state | walk_speed: 112}}

    {:noreply, entered} = CommandHandler.entered_after_warp(session)

    assert entered.homunculus.owner_walk_speed == 112
  end

  test "EXP equality recopies the owner's current speed without gaining a level" do
    character = insert_character()
    row = insert_homunculus(character.id, %{level: 1, exp: 0})
    {:ok, required} = Aesir.ZoneServer.Mmo.Homunculus.ExpTable.exp_for(1)
    owner = %{player() | character_id: character.id, walk_speed: 112}

    companion = %{
      homunculus()
      | id: row.id,
        owner_character_id: character.id,
        level: 1,
        exp: required - 1,
        owner_walk_speed: 150
    }

    session = active_session(owner: owner, homunculus: companion)

    assert {:noreply, progressed} = CommandHandler.cast({:gain_exp, 700, 1, @map}, session)
    assert progressed.homunculus.level == 1
    assert progressed.homunculus.exp == required
    assert progressed.homunculus.owner_walk_speed == 112
  end

  test "a Homunculus warp lands only for the exact living endpoint, even on its own cell" do
    session = active_session()
    test_pid = self()

    reject(&Movement.set_position/4)

    expect(Movement, :warp_position, 2, fn :homunculus, 700, warped, @map ->
      send(test_pid, {:warped, warped.x, warped.y})
      Mimic.call_original(Movement, :warp_position, [:homunculus, 700, warped, @map])
    end)

    moving = MovementHandler.move_to(session, {6, 2})
    warped = MovementHandler.warp(moving, 700, 2, 2, @map, 3, 4)

    assert {warped.homunculus.x, warped.homunculus.y} == {3, 4}
    assert warped.homunculus.movement_state == :standing
    assert warped.homunculus_runtime.movement_timer_ref == nil
    assert_received {:warped, 3, 4}

    same_cell = MovementHandler.warp(warped, 700, 3, 4, @map, 3, 4)
    assert {same_cell.homunculus.x, same_cell.homunculus.y} == {3, 4}
    assert_received {:warped, 3, 4}

    assert MovementHandler.warp(warped, 700, 2, 2, @map, 4, 2) == warped
    assert MovementHandler.warp(warped, 701, 3, 4, @map, 4, 2) == warped
    dead = %{warped | homunculus: %{warped.homunculus | hp: 0}}
    assert MovementHandler.warp(dead, 700, 3, 4, @map, 4, 2) == dead
  end

  test "a Homunculus warp removes it from its map: statuses, attack, delay, vanish then appear" do
    session = active_session()

    session = %{
      session
      | homunculus: %{session.homunculus | action_state: :attacking, target: {:mob, 9}},
        homunculus_runtime: %{
          session.homunculus_runtime
          | last_basic_attack_at_ms: System.monotonic_time(:millisecond)
        }
    }

    :ok = StatusStorage.apply_status(:homunculus, 700, :sc_stop, val1: 1, duration: 60_000)
    :ok = StatusStorage.apply_status(:homunculus, 700, :sc_blessing, val1: 5, duration: 60_000)

    warped = MovementHandler.warp(session, 700, 2, 2, @map, 3, 4)

    refute StatusStorage.has_status?(:homunculus, 700, :sc_stop)
    assert StatusStorage.has_status?(:homunculus, 700, :sc_blessing)
    assert warped.homunculus.action_state == :idle
    assert warped.homunculus.target == nil
    assert warped.homunculus_runtime.last_basic_attack_at_ms == nil

    {:messages, messages} = Process.info(self(), :messages)

    visibility =
      for {:"$gen_cast", {:visibility, event}} <- messages, elem(event, 1) == 700, do: event

    assert visibility == [
             {:homunculus_vanished, 700, DespawnReason.teleport()},
             {:homunculus_entered_view, 700}
           ]
  end

  test "a Homunculus warp cancels its cast and tells the players in view" do
    session = active_session()
    casting = %{token: make_ref(), skill_id: 8001, level: 1, target: :self, fixed: 0, total: 1000}

    session = %{
      session
      | homunculus: %{session.homunculus | action_state: :casting, casting: casting}
    }

    test_pid = self()

    stub(Broadcast, :to_in_range, fn map, x, y, _range, packet ->
      send(test_pid, {:broadcast, map, x, y, packet})
      :ok
    end)

    warped = MovementHandler.warp(session, 700, 2, 2, @map, 3, 4)

    assert warped.homunculus.casting == nil
    assert_received {:broadcast, @map, 2, 2, %CastCancel{gid: 700}}
  end

  test "cancelling a cast without a warp broadcasts its cancel exactly once" do
    session = active_session()

    casting = %{
      token: make_ref(),
      skill_id: 8_001,
      level: 1,
      target: :self,
      fixed: 0,
      total: 1_000
    }

    session = %{
      session
      | homunculus: %{session.homunculus | action_state: :casting, casting: casting}
    }

    test_pid = self()

    stub(Broadcast, :to_in_range, fn @map, 2, 2, _, packet ->
      send(test_pid, {:cast_packet, packet})
      :ok
    end)

    cancelled = CastingHandler.cancel(session)
    assert cancelled.homunculus.casting == nil
    assert_received {:cast_packet, %CastCancel{gid: 700}}
    CastingHandler.cancel(cancelled)
    refute_received {:cast_packet, %CastCancel{}}
  end

  test "a timed cast broadcasts its homunculus identity, target and duration" do
    session = active_session()

    info = %{
      skill_id: 8_001,
      level: 1,
      target: {:unit, {:mob, 910}},
      fixed: 0,
      total: 1_000,
      element: :neutral
    }

    stub(Aesir.ZoneServer.Mmo.Skill.Interpreter, :begin_cast, fn _,
                                                                 8_001,
                                                                 1,
                                                                 {:unit, {:mob, 910}} ->
      {:casting, session.homunculus, info}
    end)

    test_pid = self()

    stub(Broadcast, :to_in_range, fn @map, 2, 2, _, packet ->
      send(test_pid, {:cast_packet, packet})
      :ok
    end)

    assert {:ok, casting} = CastingHandler.begin(session, 8_001, 1, {:unit, {:mob, 910}})

    assert_received {:cast_packet,
                     %Aesir.Net.SkillCasting{
                       src_id: 700,
                       target_id: 910,
                       skill_id: 8_001,
                       cast_time: 1_000
                     }}

    CastingHandler.cancel(casting)
  end

  test "a use the reference ends without its effect commits the homunculus silently" do
    session = active_session()

    stub(Aesir.ZoneServer.Mmo.Skill.Interpreter, :begin_cast, fn _, 8_001, 1, _target ->
      {:skipped, session.homunculus, :target_dead}
    end)

    assert {:ok, committed} = CastingHandler.begin(session, 8_001, 1, :self)
    assert committed.homunculus.action_state == :idle
    assert committed.homunculus.casting == nil
  end

  test "missing food falls through to aggressive combat instead of selecting feed forever" do
    register_mob(900, 8, 2)

    config =
      config(
        stance: :aggressive,
        auto_feed: true,
        auto_feed_threshold: 11
      )

    session = active_session(homunculus: %{homunculus() | hunger: 10, ai_config: config})

    refute HungerHandler.food_available?(
             session.homunculus.class_id,
             session.game_state.inventory
           )

    {:noreply, chasing} = ai_tick(session)

    assert chasing.homunculus.target == {:mob, 900}
    assert chasing.homunculus.movement_state == :moving
    assert is_reference(chasing.homunculus_runtime.movement_timer_ref)
  end

  test "available food executes one durable feed and publishes exact inventory and private deltas" do
    character = insert_character()
    row = insert_homunculus(character.id, %{hunger: 10, intimacy_hundredths: 25_100})

    {:ok, item} =
      InventoryPersistence.insert_item(character.id, %{nameid: 537, amount: 2, identify: 1})

    inventory = PlayerState.from_list([item])
    owner = %{player() | character_id: character.id, inventory: inventory}

    config = config(auto_feed: true, auto_feed_threshold: 11)

    companion = %{
      homunculus()
      | id: row.id,
        owner_character_id: character.id,
        hunger: 10,
        intimacy_hundredths: 25_100,
        ai_config: config
    }

    session = active_session(owner: owner, homunculus: companion)
    assert {:ok, 0} = HungerHandler.food_index(companion.class_id, inventory)

    {:noreply, fed} = ai_tick(session)

    assert fed.homunculus.hunger == 20
    assert fed.homunculus.intimacy_hundredths == 25_150
    assert fed.game_state.inventory[0].amount == 1
    refute fed.homunculus_runtime.private_dirty

    assert %Homunculus{hunger: 20, intimacy_hundredths: 25_150} =
             Persistence.load_for_character(character.id)

    assert [%InventoryItem{amount: 1}] = InventoryPersistence.load_inventory(character.id)

    assert_received {:send, :gameplay, {:item_removed, %ItemRemoved{amount: 1}}}

    assert_received {:send, :bulk,
                     {:homunculus_private_state, %HomunculusPrivateState{hunger: 20}}}

    refute_received {:send, :gameplay, {:item_removed, %ItemRemoved{}}}
    refute_received {:send, :bulk, {:homunculus_private_state, %HomunculusPrivateState{}}}
  end

  test "assist joins the owner's exact typed target on the same tick" do
    register_mob(920, 8, 2)
    session = active_session()
    session = %{session | game_state: %{session.game_state | combat_target_id: 920}}

    {:noreply, chasing} = ai_tick(session)

    assert chasing.homunculus.target == {:mob, 920}
    assert chasing.homunculus.movement_state == :moving
  end

  test "retaliation recognizes exact owner and Homunculus typed targets" do
    for {id, target_ref} <- [
          {930, {:player, 42}},
          {931, {:homunculus, 700}}
        ] do
      register_mob(id, 8, 2, target_ref)
      {:noreply, chasing} = ai_tick(active_session())

      assert chasing.homunculus.target == {:mob, id}
      assert chasing.homunculus.movement_state == :moving

      UnitRegistry.unregister_unit(:mob, id)
      SpatialIndex.remove_unit(:mob, id)
    end
  end

  test "retaliation false does not join a hostile targeting the owner" do
    register_mob(940, 8, 2, {:player, 42})
    session = active_session(homunculus: %{homunculus() | ai_config: config(retaliate: false)})

    {:noreply, unchanged} = ai_tick(session)

    assert unchanged.homunculus.target == nil
    assert unchanged.homunculus_runtime.movement_timer_ref == nil
  end

  test "AI casts Mental Change with its real cost, status, and cooldown" do
    skill_config = auto_skill_config(8_004, :self)

    companion = %{
      homunculus()
      | class_id: 6_009,
        sp: 150,
        max_sp: 150,
        learned_skills: %{8_004 => 1},
        ai_config: skill_config
    }

    {:noreply, cast} = ai_tick(active_session(homunculus: companion))

    assert cast.homunculus.sp == if(GameMode.mode() == :pre_renewal, do: 150, else: 50)
    assert cast.homunculus.action_state == :idle
    assert cast.homunculus.casting == nil
    assert cast.homunculus.cooldowns[8_004] > System.monotonic_time(:millisecond)
    assert is_reference(cast.homunculus_runtime.cooldown_timer_ref)
    assert StatusStorage.has_status?(:homunculus, companion.world_gid, :sc_change)
  end

  test "AI rejects Healing Touch after its owner disappears" do
    skill_config = auto_skill_config(8_001, :self, auto_cast_sp_reserve_percent: 0)
    companion = %{homunculus() | learned_skills: %{8_001 => 1}, ai_config: skill_config}
    session = active_session(homunculus: companion)
    UnitRegistry.unregister_unit(:player, session.game_state.character_id)

    {:noreply, rejected} = ai_tick(session)

    assert rejected.homunculus.sp == companion.sp
    assert rejected.homunculus.cooldowns == %{}
  end

  test "AI casts Urgent Escape as an instant owner and Lif self buff" do
    skill_config = auto_skill_config(8_002, :self)

    companion = %{
      homunculus()
      | learned_skills: %{8_002 => 1},
        ai_config: skill_config
    }

    {:noreply, cast} = ai_tick(active_session(homunculus: companion))

    assert cast.homunculus.sp == 30
    assert cast.homunculus.action_state == :idle
    assert cast.homunculus.casting == nil
    assert cast.homunculus.cooldowns[8_002] > System.monotonic_time(:millisecond)
    assert StatusStorage.has_status?(:player, 42, :sc_avoid)
    assert StatusStorage.has_status?(:homunculus, companion.world_gid, :sc_avoid)
  end

  test "automatic SP reserve blocks while the existing manual cast crosses it" do
    skill_config = auto_skill_config(8_004, :self, auto_cast_sp_reserve_percent: 20)

    companion = %{
      homunculus()
      | class_id: 6_009,
        sp: 100,
        max_sp: 120,
        learned_skills: %{8_004 => 1},
        ai_config: skill_config
    }

    {:noreply, blocked} = ai_tick(active_session(homunculus: companion))
    assert blocked.homunculus.sp == 100
    assert blocked.homunculus.cooldowns == %{}

    assert {:ok, manually_cast} = CastingHandler.begin(blocked, 8_004, 1, :self)
    assert manually_cast.homunculus.sp == if(GameMode.mode() == :pre_renewal, do: 120, else: 0)
    assert manually_cast.homunculus.cooldowns[8_004] > System.monotonic_time(:millisecond)
  end

  test "dirty tick emits one private state and clears dirty while clean and stale ticks emit none" do
    dirty = active_session()
    dirty = %{dirty | homunculus_runtime: %{dirty.homunculus_runtime | private_dirty: true}}

    {:noreply, published} = ai_tick(dirty)
    refute published.homunculus_runtime.private_dirty

    assert_received {:send, :bulk, {:homunculus_private_state, %HomunculusPrivateState{}}}
    refute_received {:send, :bulk, {:homunculus_private_state, %HomunculusPrivateState{}}}

    {:noreply, clean} = ai_tick(published)
    refute clean.homunculus_runtime.private_dirty
    refute_received {:send, :bulk, {:homunculus_private_state, %HomunculusPrivateState{}}}

    ref = clean.homunculus_runtime.ai_timer_ref
    assert {:noreply, stale} = CommandHandler.info(:ai_tick, make_ref(), clean)
    assert stale.homunculus_runtime.ai_timer_ref == ref
    refute_received {:send, :bulk, {:homunculus_private_state, %HomunculusPrivateState{}}}
  end

  test "passive remains idle while aggressive starts a chase through the movement handler" do
    register_mob(960, 8, 2)

    {:noreply, passive_after} = ai_tick(active_session())
    assert passive_after.homunculus_runtime.movement_timer_ref == nil

    companion = %{homunculus() | ai_config: config(stance: :aggressive)}
    {:noreply, chasing} = ai_tick(active_session(homunculus: companion))

    assert chasing.homunculus.target == {:mob, 960}
    assert chasing.homunculus.movement_state == :moving
    assert is_reference(chasing.homunculus_runtime.movement_timer_ref)
    assert is_reference(chasing.homunculus_runtime.ai_timer_ref)
  end

  test "stale AI delivery neither mutates state nor creates a second timer chain" do
    armed = AiHandler.arm(active_session())
    ref = armed.homunculus_runtime.ai_timer_ref

    assert {:noreply, unchanged} = CommandHandler.info(:ai_tick, make_ref(), armed)
    assert unchanged.homunculus_runtime.ai_timer_ref == ref
  end

  defp ai_tick(session) do
    armed = AiHandler.arm(session)
    AiHandler.tick(armed.homunculus_runtime.ai_timer_ref, armed)
  end

  defp active_session(overrides \\ []) do
    owner = Keyword.get(overrides, :owner, player())
    companion = Keyword.get(overrides, :homunculus, homunculus())

    UnitRegistry.register_unit(:player, owner.character_id, PlayerState, owner, self())
    SpatialIndex.add_unit(:player, owner.character_id, owner.x, owner.y, owner.map_name)

    UnitRegistry.register_unit(
      :homunculus,
      companion.world_gid,
      HomunculusState,
      companion,
      self()
    )

    SpatialIndex.add_unit(
      :homunculus,
      companion.world_gid,
      companion.x,
      companion.y,
      companion.map_name
    )

    session = %SessionState{game_state: owner, connection_pid: self(), homunculus: companion}

    runtime = %{
      session.homunculus_runtime
      | clocks_online: true,
        active_deadline_ms: Clock.fresh_active_deadline(Clock.now_ms())
    }

    %{session | homunculus_runtime: runtime}
  end

  defp player do
    %PlayerState{
      character_id: 42,
      character_name: "Owner",
      account_id: 43,
      map_name: @map,
      x: 2,
      y: 2,
      dir: 0,
      action_state: :idle,
      movement_state: :standing,
      walk_speed: 150,
      combat_target_id: nil,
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
        current_state: %CurrentState{hp: 100, sp: 100},
        progression: %PlayerProgression{base_level: 20, job_level: 20, learned_skills: %{}}
      },
      visible_players: MapSet.new(),
      visible_mobs: MapSet.new(),
      visible_homunculi: MapSet.new(),
      visible_warps: MapSet.new(),
      visible_npcs: MapSet.new(),
      visible_shops: MapSet.new(),
      visible_items: MapSet.new(),
      visible_skill_units: MapSet.new(),
      party_id: 0
    }
  end

  defp homunculus do
    build(:homunculus_state,
      id: 1,
      owner_character_id: 42,
      owner_session_pid: self(),
      class_id: 6_001,
      name: "Lif",
      lifecycle: :active,
      hp: 100,
      max_hp: 100,
      sp: 50,
      max_sp: 50,
      hunger: 50,
      world_gid: 700,
      map_name: @map,
      x: 2,
      y: 2,
      action_state: :idle,
      movement_state: :standing
    )
  end

  defp config(overrides) do
    Config.default()
    |> Map.from_struct()
    |> Map.merge(Map.new(overrides))
    |> then(&struct!(Config, &1))
  end

  defp auto_skill_config(id, target, overrides \\ []) do
    spec = %{id: id, target: target, allowed_thresholds: []}
    config = Config.default([spec])
    skill = %{config.skills[id] | mode: :auto}

    config
    |> Map.from_struct()
    |> Map.merge(Map.new(overrides))
    |> Map.put(:skills, %{id => skill})
    |> then(&struct!(Config, &1))
  end

  defp register_mob(id, x, y, target_ref \\ nil) do
    definition = %MobDefinition{
      id: 1_001,
      aegis_name: "PORING",
      name: "Poring",
      level: 1,
      hp: 50,
      stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      attack_range: 1,
      size: :medium,
      race: :plant,
      element: {:water, 1},
      walk_speed: 200,
      attack_delay: 500,
      attack_motion: 500,
      client_attack_motion: 500,
      damage_motion: 200
    }

    mob =
      %MobState{
        instance_id: id,
        mob_id: definition.id,
        mob_data: definition,
        spawn_ref: nil,
        x: x,
        y: y,
        map_name: @map,
        hp: definition.hp,
        sp: 0,
        target_ref: target_ref,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: definition.hp, max_sp: 0)

    UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    SpatialIndex.add_unit(:mob, id, x, y, @map)
  end

  defp insert_character do
    suffix = System.unique_integer([:positive])
    username = "airt#{suffix}"

    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        username: username,
        userid: username,
        user_pass: "password",
        email: "airt#{suffix}@example.com"
      })
      |> Repo.insert()

    {:ok, character} =
      %Character{}
      |> Character.changeset(%{
        account_id: account.id,
        char_num: 0,
        name: "AIRT#{suffix}",
        class: 1,
        base_level: 99,
        str: 10,
        agi: 10,
        vit: 10,
        int: 10,
        dex: 10,
        luk: 10
      })
      |> Repo.insert()

    character
  end

  defp insert_homunculus(character_id, attrs) do
    defaults = %{
      character_id: character_id,
      class_id: 6_001,
      name: "Lif",
      hp: 100,
      max_hp: 100,
      sp: 50,
      max_sp: 50
    }

    {:ok, homunculus} =
      %Homunculus{}
      |> Homunculus.changeset(Map.merge(defaults, attrs))
      |> Repo.insert()

    homunculus
  end
end
