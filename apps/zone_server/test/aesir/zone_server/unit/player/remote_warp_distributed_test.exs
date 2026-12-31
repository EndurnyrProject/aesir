defmodule Aesir.ZoneServer.Unit.Player.RemoteWarpDistributedTest do
  @moduledoc """
  Warps to a map another node runs. The test process is the player's session
  here, and a read of a map this node does not run raises.
  """
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.TestWait
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.MapMove
  alias Aesir.Net.Resurrect
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.ZoneServerInfo
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Destination
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.MapRegistry
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.EquipAutocast
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: UnitManager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage, as: UnitStorage
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlTeleport
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry, as: StatusRegistry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.StandInZone
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Relay
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @moduletag :capture_log

  @here "prontera"
  @also_here "geffen"
  @port 5_299

  setup :set_mimic_from_context

  setup_all do
    map = "remote_#{System.unique_integer([:positive])}"
    peer = ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: [map])
    :ok = :erpc.call(peer, Application, :ensure_loaded, [:zone_server])
    :ok = :erpc.call(peer, StatusRegistry, :load_definitions, [])
    cache = :erpc.call(peer, EtsTable, :table_for, [:map_cache])
    true = :erpc.call(peer, :ets, :insert, [cache, {map, MapData.new(map, 300, 300)}])
    :ok = :erpc.call(peer, Owner, :set_guard, [true])
    :ok = :erpc.call(peer, StandInZone, :open, [@port])
    # Drive passes explicitly, including the first 100 ms of a storm.
    {:ok, _pid} =
      :erpc.call(peer, GenServer, :start, [
        UnitManager,
        [tick_interval: 120_000],
        [name: UnitManager]
      ])

    # A real zone has read its skills by the time players walk on it.
    _skills = :erpc.call(peer, Catalog, :all, [])
    %{peer: peer, map: map}
  end

  setup %{peer: peer, map: map} do
    setup_ets_tables(%{})
    :ok = SessionTimers.init()
    :ok = CastleStore.init()
    castle = hd(CastleDb.all())
    down = "#{map}_down"
    unplaced = "#{map}_unplaced"

    for name <- [@here, @also_here, castle.map, map, down, unplaced] do
      :ets.insert(EtsTable.table_for(:map_cache), {name, MapData.new(name, 300, 300)})
    end

    :ok =
      Placement.reload(
        config: [],
        maps: [@here, @also_here, castle.map, map, down],
        castle_maps: []
      )

    here = [@here, @also_here, castle.map]

    start_supervised!(
      {Agent,
       fn ->
         for name <- here, do: Registry.register(MapRegistry, {:unit, name}, nil)
       end}
    )

    assert_eventually(fn -> Owner.lookup(map) == {:remote, peer} end, 20_000)
    assert_eventually(fn -> match?({:ok, %{port: @port}}, online_zone(peer)) end, 20_000)
    :ok = Owner.set_guard(true)

    on_exit(fn ->
      Owner.set_guard(false)
      Placement.reload(maps: [])
    end)

    stub(CharacterPersistence, :update_position, fn _id, _x, _y, _map -> {:ok, nil} end)
    stub(CharacterPersistence, :update_stats, fn _id, _vitals, _opts -> {:ok, nil} end)
    stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, nil} end)
    {:ok, down: down, unplaced: unplaced, castle: castle}
  end

  describe "a map another node runs" do
    test "the player leaves its map as on any warp and its client is sent to that node", ctx do
      %{peer: peer, map: map} = ctx
      block(peer, map, {20, 20})
      %{game_state: %{character_id: id}} = state = session()
      :ok = Lifecycle.subscribe()
      :ok = StatusStorage.apply_status(:player, id, :sc_cloaking, duration: 60_000)
      watcher = watched_by(state)
      :ok = Movement.mark_dirty(@here, :player, id, 1)
      {state, room} = in_waiting_room(state)

      assert {:ok, warped} = WarpHandler.warp(state, map <> ".gat", 20, 20)

      assert %{map_name: ^map, x: 19, y: 19, pending_map_load: :warp, waiting_room: nil} =
               warped.game_state

      assert SpatialIndex.get_position(id) == {:error, :not_found}
      assert SpatialIndex.get_visible_players(id) == []
      assert id not in SpatialIndex.get_visible_players(watcher)
      assert Movement.drain_dirty(@here) == []
      refute match?({:ok, _room}, WaitingRoom.get(room))
      refute StatusStorage.has_status?(:player, id, :sc_cloaking)
      assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^id}}}

      assert_received {:unit_lifecycle, %{unit_id: ^id, old_map: @here, new_map: ^map}}
      refute_received {:unit_lifecycle, _event}

      assert_redirected(warped, map)
      # The steps of the destination are left to the arrival.
      refute_received {:"$gen_cast", {:stats, :recalculate}}
      Broadcast.publish_mob_despawn(map, 7)
      refute_receive {:mob_despawned, 7}, 100

      assert arrive(peer, warped) == {map, 19, 19}
      refute_received {:unit_lifecycle, _event}
    end

    test "a refused move changes nothing", ctx do
      %{peer: peer, map: map} = ctx

      %{game_state: %{character_id: id} = player} =
        state =
        session(%{
          inside_npc_areas: [1],
          vending_shop: %{shop_id: "shop", title: "Pots", items: []},
          movement_state: :moving,
          walk_path: [{151, 150}]
        })

      :ok = StatusStorage.apply_status(:player, id, :sc_cloaking, duration: 60_000)
      {state, room} = in_waiting_room(state)
      player = %{player | waiting_room: room}

      refused = fn dest, reason ->
        assert WarpHandler.warp(state, dest, 20, 20) == {:error, reason, state}
        assert SpatialIndex.get_position(id) == {:ok, {150, 150, @here}}
        assert {:ok, {_module, ^player, _pid}} = UnitRegistry.get_unit(:player, id)
        assert StatusStorage.has_status?(:player, id, :sc_cloaking)
        assert {:ok, %{members: [_player]}} = WaitingRoom.get(room)
        assert Process.info(self(), :messages) == {:messages, []}
      end

      refused.("no_such_map", :map_not_found)
      refused.(ctx.down, :map_unavailable)

      SessionManager.end_session(id)
      refused.(map, :map_unavailable)
      log_in(id)

      :ok = SessionManager.unregister_server(:erpc.call(peer, ServerInfo, :server_id, []))
      assert_eventually(fn -> online_zone(peer) == {:error, :map_unavailable} end, 20_000)
      refused.(map, :map_unavailable)
      :ok = :erpc.call(peer, StandInZone, :open, [@port])
      assert_eventually(fn -> match?({:ok, _zone}, online_zone(peer)) end, 20_000)

      # The node is stopping: the map is still listed, its tables or its registry gone.
      describe = [map, Destination, :describe, [map, 20, 20, 0]]
      without = &:erpc.call(peer, ZonePeer, :without_table, [&1, {Owner, :run_local, describe}])
      assert without.(MapRegistry) == {:error, :not_owner}
      cache = :erpc.call(peer, EtsTable, :table_for, [:map_cache])
      assert without.(cache) == {:ok, {:error, :map_unavailable}}
    end

    test "a script goes on as the player on the way", %{map: map} do
      state = session()
      request = {:npc, {:script_apply, {:warp, map, 20, 20}}}

      assert {:reply, {:ok, %{map_name: ^map}}, moved} =
               PlayerSession.handle_call(request, {self(), make_ref()}, state)

      assert_redirected(moved, map)

      ctx = session() |> Ctx.from_session({:item, 501}) |> Dsl.warp(map, 20, 20)
      assert ctx.game_state.map_name == map
      assert_redirected(ctx.session_state, map)

      # The connection the script started with is on its way out.
      assert Ctx.client_pid(ctx) == self()

      assert %{status: :ok, failures: []} = ctx = Dsl.warp(ctx, :random)
      assert [{:movement, {:warp, ^map, _x, _y}}] = ctx.session_state.handoff.deferred
    end
  end

  test "a map this node runs or no zone places is loaded without a redirect", ctx do
    # The guard knows only the maps that run.
    Owner.set_guard(false)

    for dest <- [@also_here, ctx.unplaced] do
      assert {:ok, %{handoff: nil} = warped} = WarpHandler.warp(session(), dest, 20, 21)

      assert warped.connection_pid != self()
      assert [{:send, :control, {:map_move, move}}] = client_got()
      assert %MapMove{map_name: ^dest, x: 20, y: 21} = move
      assert_received {:"$gen_cast", {:stats, :recalculate}}
      refute_received {:"$gen_cast", {:stats, :recalculate}}
      Broadcast.publish_mob_despawn(dest, 7)
      assert_receive {:mob_despawned, 7}
    end
  end

  describe "a warp followed by a push in the same step" do
    test "a counter Teleport's client arrives at the cell the push left the player on", ctx do
      %{peer: peer, map: map} = ctx
      # A wall only the node running the map knows of.
      block(peer, map, {17, 17})
      {block, state} = teleporting_block(session(%{save_map: map, save_x: 20, save_y: 20}))

      {:noreply, pushed} = PlayerSession.handle_cast(block, state)

      assert %{map_name: ^map, x: 18, y: 18} = pushed.game_state
      assert_redirected(pushed, map)
      assert arrive(peer, pushed) == {map, 18, 18}
    end

    test "a counter field after the Teleport is laid on its cell, before the push", ctx do
      %{peer: peer, map: map} = ctx
      clear_fields(peer, map)
      bystander = standing_on(peer, map, {20, 20})
      state = session(%{save_map: map, save_x: 20, save_y: 20})
      # Safety Wall on itself, then Pneuma, which a wall refuses.
      {block, state} = teleporting_block(state, [counter(12, 1), counter(25, 1)])

      before = :erpc.call(peer, UnitManager, :default_clock, [])
      {:noreply, pushed} = PlayerSession.handle_cast(block, state)
      laid = :erpc.call(peer, UnitManager, :default_clock, [])

      id = pushed.game_state.character_id
      assert %{map_name: ^map} = pushed.game_state
      assert {pushed.game_state.x, pushed.game_state.y} != {20, 20}
      assert_redirected(pushed, map)

      assert [wall] = :erpc.call(peer, UnitStorage, :all, [])
      assert %{skill_id: 12, caster_id: ^id, map_name: ^map, cells: [{20, 20}]} = wall

      assert [%{type: :sc_safetywall}] =
               :erpc.call(peer, StatusStorage, :get_unit_statuses, bystander)

      # 5 s at level 1, on the owner's clock.
      assert wall.expires_at in (before + 5_000)..(laid + 5_000)
      assert UnitStorage.all() == []
    end

    test "Heaven's Drive strikes the destination before the client arrives", %{
      peer: peer,
      map: map
    } do
      mob_on(peer, map, {22, 22})
      {:ok, moved} = WarpHandler.warp(session(), map, 20, 20)
      id = moved.game_state.character_id
      [proc] = when_hit(moved.game_state, [counter(91, 1)])

      {:noreply, state} = PlayerSession.handle_cast(proc, moved)

      assert state.handoff.deferred == []
      assert_receive {:mob, {:"$gen_cast", {:combat, {:apply_damage, damage, ^id, _}}}}, 1_000
      assert damage > 0
      refute_received {:mob, {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}}
      assert {:error, :not_found} = :erpc.call(peer, UnitRegistry, :get_unit, [:player, id])
    end

    test "Quagmire catches a monster before import and lasts while the caster is on the way", %{
      peer: peer,
      map: map
    } do
      clear_fields(peer, map)
      mob = mob_on(peer, map, {22, 22})
      moved = in_transit(peer, map)
      [proc] = when_hit(moved.game_state, [counter(92, 1)])

      {:noreply, _state} = PlayerSession.handle_cast(proc, moved)

      assert :erpc.call(peer, StatusStorage, :has_status?, [:mob, mob, :sc_quagmire])
      :ok = :erpc.call(peer, UnitManager, :tick, [])
      assert [%{skill_id: 92}] = :erpc.call(peer, UnitStorage, :all, [])
    end

    for {skill, opts} <- [
          mg_thunderstorm: [],
          wz_stormgust: [],
          wz_vermilion: [],
          wz_meteor: [state: %{meteor: 1}]
        ] do
      test "#{skill} strikes on the destination while its caster is still loading", %{
        peer: peer,
        map: map
      } do
        clear_fields(peer, map)
        mob_on(peer, map, {20, 20})
        %{game_state: player} = in_transit(peer, map)
        id = player.character_id

        {:ok, field} =
          Unit.place(player, unquote(skill), 1, {20, 20}, unquote(Macro.escape(opts)))

        player =
          update_in(player.stats.combat_stats, &%{&1 | matk: 500, matk_min: 500, matk_max: 500})

        :ok = UnitRegistry.update_unit_state(:player, id, player)
        manager = :erpc.call(peer, Process, :whereis, [UnitManager])
        :ok = :erpc.call(peer, UnitManager, :tick, [manager, field.created_at])

        if field.skill_name == :wz_meteor do
          refute_received {:mob, {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}}
          :ok = :erpc.call(peer, UnitManager, :tick, [manager, field.created_at + 700])
        end

        assert_receive {:mob, {:"$gen_cast", {:combat, {:apply_damage, damage, ^id, _}}}}, 1_000
        assert damage > 0
      end
    end

    test "Sanctuary uses the current heal bonus until the caster leaves the map", %{
      peer: peer,
      map: map
    } do
      clear_fields(peer, map)
      mob_on(peer, map, {20, 20})
      %{game_state: player} = in_transit(peer, map)
      {:ok, field} = Unit.place(player, :pr_sanctuary, 1, {20, 20})
      manager = :erpc.call(peer, Process, :whereis, [UnitManager])

      boosted = put_in(player.stats.modifiers.equipment[:heal_power], 50)
      :ok = UnitRegistry.update_unit_state(:player, player.character_id, boosted)
      :ok = :erpc.call(peer, UnitManager, :tick, [manager, field.created_at])
      assert_receive {:mob, {:"$gen_cast", {:unit, {:heal, 150}}}}, 1_000

      :ok =
        UnitRegistry.update_unit_state(:player, player.character_id, %{boosted | map_name: @here})

      :ok = :erpc.call(peer, UnitManager, :tick, [manager, field.created_at + 1_000])
      assert [] = :erpc.call(peer, UnitStorage, :all, [])
      refute_received {:mob, {:"$gen_cast", {:unit, {:heal, _}}}}
    end

    test "a field still acts between the export and the arrival of its caster", ctx do
      %{peer: peer, map: map} = ctx
      clear_fields(peer, map)
      mob_on(peer, map, {20, 20})
      %{game_state: player} = moved = in_transit(peer, map)
      id = player.character_id
      {:ok, field} = Unit.place(player, :pr_sanctuary, 1, {20, 20})
      manager = :erpc.call(peer, Process, :whereis, [UnitManager])
      tick = &:erpc.call(peer, UnitManager, :tick, [manager, field.created_at + &1])

      boosted = put_in(player.stats.modifiers.equipment[:heal_power], 50)
      {target, from, state} = pulled(peer, %{moved | game_state: boosted})
      {export, relay} = Handoff.export(state, target)

      # Neither node has a row of the player now.
      for zone <- [node(), peer],
          do:
            assert(
              :erpc.call(zone, UnitRegistry, :get_unit, [:player, id]) == {:error, :not_found}
            )

      :ok = tick.(0)
      assert_receive {:mob, {:"$gen_cast", {:unit, {:heal, 150}}}}, 1_000

      GenServer.reply(from, {:ok, export})
      assert {:ok, {^map, 20, 20}} = PlayerSession.await_import(target)
      assert_receive {:"$gen_cast", :handoff_confirmed}, 2_000
      {:noreply, _relay} = PlayerSession.handle_cast(:handoff_confirmed, relay)
      :ok = tick.(1_000)
      assert_receive {:mob, {:"$gen_cast", {:unit, {:heal, _}}}}, 1_000

      ref = Process.monitor(target)
      Process.exit(target, :kill)
      assert_receive {:DOWN, ^ref, :process, ^target, :killed}, 1_000
      :ok = tick.(2_000)
      assert :erpc.call(peer, UnitStorage, :all, []) == []
    end

    test "an autocast still queued at the redirect lays its field there once", ctx do
      %{peer: peer, map: map} = ctx
      clear_fields(peer, map)
      {:ok, moved} = WarpHandler.warp(session(), map, 20, 20)

      # With the map gone the field is refused, not laid here.
      stranded = %{moved.game_state | map_name: ctx.down}
      assert Unit.place(stranded, :mg_safetywall, 1, {20, 20}) == {:error, :map_unavailable}

      [proc] = when_hit(moved.game_state, [counter(12, 1)])
      {:noreply, state} = PlayerSession.handle_cast(proc, moved)

      assert [%{skill_id: 12, cells: [{20, 20}]}] = :erpc.call(peer, UnitStorage, :all, [])
      assert UnitStorage.all() == []
      assert state.handoff.deferred == []
      assert arrive(peer, state) == {map, 20, 20}
    end

    test "the client is redirected once, after the push", %{map: map} do
      WarpHandler.holding_map_move(session(), nil, fn state ->
        {:ok, warped} = WarpHandler.warp(state, map, 20, 20)
        assert client_got() == []
        assert warped.connection_pid == state.connection_pid
        {:noreply, pushed} = MovementHandler.handle_own_blow({30, 20}, 5, [], warped)
        send(self(), {:pushed, pushed.game_state.x})
        pushed
      end)
      |> assert_redirected(map)

      assert_received {:pushed, 15}
    end

    test "a second warp replaces the first, on that map or back to this node", %{map: map} do
      again =
        WarpHandler.holding_map_move(session(), nil, fn state ->
          {:ok, first} = WarpHandler.warp(state, map, 20, 20)
          {:ok, %{pending_warp: random}} = AlTeleport.on_menu_reply(first.game_state, %{id: 1}, 1)
          assert {^map, _x, _y} = random
          {:ok, second} = WarpHandler.warp(first, map, 40, 41)
          assert second.handoff.ticket.token != first.handoff.ticket.token
          second
        end)

      assert %{map_name: ^map, x: 40, y: 41} = again.game_state
      assert_redirected(again, map)

      back =
        WarpHandler.holding_map_move(session(), nil, fn state ->
          {:ok, first} = WarpHandler.warp(state, map, 20, 20)
          {:ok, second} = WarpHandler.warp(first, @also_here, 30, 31)
          %{account_id: account, character_id: id} = second.game_state
          token = first.handoff.ticket.token

          assert SessionManager.consume_zone_token(account, id, token) ==
                   {:error, :invalid_zone_token}

          second
        end)

      assert back.handoff == nil
      assert [{:send, :control, {:map_move, move}}] = client_got()
      assert %MapMove{map_name: @also_here, x: 30, y: 31} = move
    end
  end

  describe "a save point on another node" do
    test "a respawn reaches it, and revives in place only when no node runs it", ctx do
      %{map: map} = ctx

      {:noreply, away} = HealthHandler.handle_restart(0, dead_session(map))
      assert %{map_name: ^map, x: 20, y: 20, action_state: :idle} = away.game_state
      assert_redirected(away, map)

      {:noreply, here} = HealthHandler.handle_restart(0, dead_session(ctx.down))
      %{character_id: id} = here.game_state
      assert %{map_name: @here, x: 150, y: 150, action_state: :idle} = here.game_state
      assert here.handoff == nil
      assert SpatialIndex.get_position(id) == {:ok, {150, 150, @here}}
      assert [{:send, _channel, {_tag, %Resurrect{gid: ^id}}} | _vitals] = client_got()
    end

    test "a castle ejection reaches it, and leaves the outsider only when no node runs it", ctx do
      %{map: map, castle: castle} = ctx

      eject = fn save_map ->
        state =
          session(%{map_name: castle.map, save_map: save_map, save_x: 20, save_y: 20})

        request = {:movement, {:castle_ejection, castle.id, castle.map, 0}}
        {:noreply, ejected} = PlayerSession.handle_cast(request, state)
        {state, ejected}
      end

      {_inside, outside} = eject.(map)
      assert %{map_name: ^map, x: 20, y: 20} = outside.game_state
      assert_redirected(outside, map)

      {inside, kept} = eject.(ctx.down)
      assert kept == inside
      assert client_got() == []
    end
  end

  defp session(attrs \\ %{}) do
    id = System.unique_integer([:positive])

    character =
      Aesir.Factory.build(:prontera_character,
        id: id,
        account_id: id,
        last_map: @here,
        last_x: 150,
        last_y: 150
      )

    player = PlayerState.new(character)
    stats = Calculator.calculate_stats(player.stats, id, [])
    player = struct!(%{player | stats: stats, pending_map_load: nil}, attrs)
    player = %{player | inside_npc_areas: MapSet.new(player.inside_npc_areas)}
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)
    {:ok, entry} = Directory.register(player)
    log_in(id)
    on_exit(fn -> SessionManager.end_session(id) end)
    connection = connection()

    build(:session_state,
      game_state: player,
      connection_pid: connection,
      connection_monitor_ref: Process.monitor(connection),
      directory_entry: entry,
      directory_monitor_ref: Process.monitor(entry)
    )
  end

  defp dead_session(save_map) do
    state = session(%{save_map: save_map, save_x: 20, save_y: 20, action_state: :dead})
    put_in(state.game_state.stats.current_state.hp, 0)
  end

  defp log_in(id) do
    login = %{username: "mover#{id}", login_id1: 1, login_id2: 2, auth_code: 3}
    :ok = SessionManager.create_session(id, login)
    :ok = SessionManager.set_user_online(id, :zone_server, id, @here)
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      Stream.repeatedly(fn -> receive do: (message -> send(test, {:client, message})) end)
      |> Stream.run()
    end)
  end

  defp online_zone(peer), do: Cluster.online_zone(ServerInfo.cluster_id(), peer)

  # Another player on the map sees this one; its session is the test process.
  defp watched_by(%{game_state: player}) do
    watcher = System.unique_integer([:positive])
    :ok = UnitRegistry.register_player(%{player | character_id: watcher}, self())
    :ok = SpatialIndex.add_player(watcher, 151, 150, @here)
    SpatialIndex.update_visibility(player.character_id, watcher, true)
    watcher
  end

  defp in_waiting_room(%{game_state: player} = state) do
    member = %WaitingRoom.Member{
      char_id: player.character_id,
      account_id: player.account_id,
      name: player.character_name
    }

    {:ok, %{room_id: room}} = WaitingRoom.create_player_room(member, "Trade", "", 5, true)
    player = %{player | waiting_room: room}
    :ok = UnitRegistry.update_unit_state(:player, player.character_id, player)
    {%{state | game_state: player}, room}
  end

  # Terrain added while the map runs, on the node running it.
  defp block(peer, map, {x, y}) do
    :ok = :erpc.call(peer, Cell, :put, [map, x, y, :test_wall, 1, [blocks_movement: true]])
    on_exit(fn -> :erpc.call(peer, Cell, :delete, [map, x, y, :test_wall, 1]) end)
  end

  defp clear_fields(peer, map),
    do: on_exit(fn -> :erpc.call(peer, UnitManager, :clear_map, [map]) end)

  defp in_transit(peer, map) do
    # Incoming directory reads run outside this test's seeded ETS tree.
    Process.delete({EtsTable, :seed})
    cache = EtsTable.table_for(:map_cache)
    true = :ets.insert_new(cache, {map, MapData.new(map, 300, 300)})
    on_exit(fn -> :ets.delete(cache, map) end)
    {:ok, moved} = WarpHandler.warp(session(), map, 20, 20)
    id = moved.game_state.character_id
    on_exit(fn -> UnitRegistry.unregister_player(id) end)

    assert_eventually(
      fn -> match?({:ok, _}, :erpc.call(peer, Directory, :whereis, [id])) end,
      5_000
    )

    moved
  end

  defp mob_on(peer, map, {x, y}) do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, instance_id: id, map_name: map, x: x, y: y, hp: 1)
    pid = :erpc.call(peer, :proc_lib, :spawn, [ZonePeer, :report, [self(), :mob]])
    :ok = :erpc.call(peer, UnitRegistry, :register_unit, [:mob, id, mob.__struct__, mob, pid])
    :ok = :erpc.call(peer, SpatialIndex, :add_unit, [:mob, id, x, y, map])

    on_exit(fn ->
      :erpc.call(peer, SpatialIndex, :remove_unit, [:mob, id])
      :erpc.call(peer, UnitRegistry, :unregister_unit, [:mob, id])
      Process.exit(pid, :kill)
    end)

    id
  end

  # A player the peer runs, on a cell of its map.
  defp standing_on(peer, map, {x, y}) do
    id = System.unique_integer([:positive])
    character = Aesir.Factory.build(:prontera_character, id: id, account_id: id, last_map: map)
    player = %{PlayerState.new(character) | x: x, y: y, pending_map_load: nil}
    :ok = :erpc.call(peer, UnitRegistry, :register_player, [player, self()])
    :ok = :erpc.call(peer, SpatialIndex, :add_player, [id, x, y, map])

    on_exit(fn ->
      :erpc.call(peer, SpatialIndex, :remove_player, [id])
      :erpc.call(peer, UnitRegistry, :unregister_player, [id])
    end)

    [:player, id]
  end

  # An equipment autocast on its wearer whenever it is hit.
  defp counter(skill_id, level) do
    flag = BattleFlags.fill_battle(0)
    %{skill_id: skill_id, level: level, rate: 1_000, force: 0, card_id: 0, flag: flag}
  end

  defp when_hit(player, counters) do
    modifiers = %{{:auto_cast, :when_hit} => counters}
    flag = BattleFlags.build(:weapon, :short, false)

    for candidate <-
          EquipAutocast.when_hit(%{equip_modifiers: modifiers}, player.character_id, flag),
        do: {:skill, {:equip_proc, candidate}}
  end

  # A melee hit its Cicada Skin Sheeding evades, countered by a Teleport to the
  # save point and by `counters`.
  defp teleporting_block(%{game_state: player} = state, counters \\ []) do
    id = player.character_id
    counters = [counter(26, 2) | counters]
    player = put_in(player.stats.modifiers.equipment[{:auto_cast, :when_hit}], counters)
    :ok = UnitRegistry.update_unit_state(:player, id, player)
    :ok = Interpreter.apply_status(:player, id, :sc_utsusemi, val1: 1, duration: 60_000)
    attacker = %{player | character_id: System.unique_integer([:positive]), x: 151, y: 151}
    :ok = UnitRegistry.register_player(attacker, self())

    proc =
      EquipProcDispatch.spec(
        PlayerState.to_combatant(attacker),
        PlayerState.to_combatant(player),
        player,
        BattleFlags.build(:weapon, :short, false)
      )

    hit = %{dmg_type: :physical, is_short: true, skill_id: nil, skill_level: nil, proc: proc}
    DamageApplication.prepare_unit_damage(:player, id, 100, hit, nil)
    assert_received {:"$gen_cast", {:combat, {:cicada_block, _block}} = block}
    {block, %{state | game_state: player}}
  end

  # Whatever the client is sent goes before the redirect; the rest waits for it.
  defp assert_redirected(state, map) do
    assert [:session_moved, {:send, :control, {:zone_server_info, info}} | before] = client_got()
    refute Enum.any?(before, &match?({:send, :control, _move}, &1))
    assert %ZoneServerInfo{map_name: ^map, ip: "127.0.0.1", port: @port} = info
    assert info.auth_token == state.handoff.ticket.token
    assert state.connection_pid == self()
  end

  # Newest first.
  defp client_got(got \\ []) do
    receive do
      {:client, message} -> client_got([message | got])
    after
      50 -> got
    end
  end

  # The cell the session on the destination node answers once it has the player is
  # the one the client is acknowledged on.
  defp arrive(peer, state) do
    {target, _from, state} = pulled(peer, state)
    assert {:noreply, %Relay{}} = PlayerSession.handle_continue(:handoff_export, state)
    assert {:ok, landing} = PlayerSession.await_import(target)
    assert_receive {:"$gen_cast", :handoff_confirmed}, 2_000
    landing
  end

  # The session on the destination node waits for the player this process holds.
  defp pulled(peer, %{game_state: %{character_id: id}} = state) do
    token = state.handoff.ticket.token
    {:handoff, meta} = SessionManager.consume_zone_token(id, id, token)
    # A real player has been online for longer than the replicas take to agree.
    online? = fn -> match?({:ok, _}, :erpc.call(peer, SessionManager, :get_online_user, [id])) end
    assert_eventually(online?, 5_000)
    args = %{handoff: meta, char_id: id, connection_pid: connection()}
    {:ok, target} = :erpc.call(peer, GenServer, :start, [PlayerSession, args])
    on_exit(fn -> Process.exit(target, :kill) end)

    assert_receive {:"$gen_call", from, {:handoff_export, ^target} = pull}, 5_000

    {:noreply, state, {:continue, :handoff_export}} = PlayerSession.handle_call(pull, from, state)
    {target, from, state}
  end
end
