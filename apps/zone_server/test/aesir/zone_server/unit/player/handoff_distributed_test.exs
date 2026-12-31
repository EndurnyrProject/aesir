defmodule Aesir.ZoneServer.Unit.Player.HandoffDistributedTest do
  @moduledoc "Live player moves between two guarded zones, without a shared database."
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Aesir.TestWait
  import Aesir.ZoneServer.SessionHelpers, only: [read_session_timer: 2]

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.CharacterStatus
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.ChatLine
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.ChatSend
  alias Aesir.Net.DamageDealt
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.PartyActionResult
  alias Aesir.Net.PartyInviteRequest
  alias Aesir.Net.SpiritSphereUpdate
  alias Aesir.TestProbe
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Gm.Commands.Zeny
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.MapRegistry
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItem
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: UnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry, as: StatusRegistry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.StandInZone
  alias Aesir.ZoneServer.Unit.Pet.PetState
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.ChatHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VisibilityHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.Player.Relay
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.Vending.Registry, as: Shops
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @moduletag :capture_log
  @here "prontera"
  @away "handoff_peer"

  {:module, barrier, beam, _} =
    defmodule Barrier do
      @moduledoc false
      def hold(target, test) do
        true = :erlang.suspend_process(target)
        send(test, {:held, target})

        receive do
          :release -> :ok
        after
          10_000 -> :ok
        end
      end
    end

  @barrier barrier
  @beam beam

  {:module, npc, npc_beam, _} =
    defmodule TimerNpc do
      use Aesir.ZoneServer.Npc,
        spawn: [%{map: "prontera", x: 90, y: 90, dir: 0, sprite: 58, name: "HomeTimer"}]

      @impl true
      def on_talk(ctx), do: ctx
      @impl true
      def on_event("OnTimer1000", ctx) do
        send(:handoff_script_probe, {:fired, node(), ctx.session_pid, getnpctimer(ctx)})
        ctx
      end
    end

  @npc npc
  @npc_beam npc_beam

  setup_all do
    cluster = ServerInfo.cluster_id()
    maps = [@here, @away]
    zones = %{"home" => [@here]}
    peer = ZonePeer.start(cluster_id: cluster, maps: maps, zones: zones)
    {:module, @barrier} = :erpc.call(peer, :code, :load_binary, [@barrier, ~c"barrier", @beam])
    {:module, @npc} = :erpc.call(peer, :code, :load_binary, [@npc, ~c"timer", @npc_beam])
    :ok = :erpc.call(peer, Application, :ensure_loaded, [:zone_server])
    :ok = :erpc.call(peer, StatusRegistry, :load_definitions, [])
    # The first use loads every module of the zone, which takes longer than a session call may.
    [_ | _] = :erpc.call(peer, Catalog, :all, [])

    for manager <- [UnitManager, StatusTickManager] do
      {:ok, _} = :erpc.call(peer, GenServer, :start, [manager, [], [name: manager]])
    end

    for zone <- [node(), peer], map <- maps do
      cache = :erpc.call(zone, EtsTable, :table_for, [:map_cache])

      if :erpc.call(zone, :ets, :insert_new, [cache, {map, MapData.new(map, 300, 300)}]) and
           zone == node(),
         do: on_exit(fn -> :ets.delete(cache, map) end)
    end

    :ok = Placement.reload(config: [zones: zones, zone: "home"], maps: maps, castle_maps: [])
    {:ok, _} = Registry.register(MapRegistry, {:unit, @here}, nil)

    {:ok, _} =
      Horde.Registry.register(Cluster.registry(), Owner.cluster_key(@here), %{
        node: node(),
        zone: "home",
        nosave: false
      })

    :ok = StandInZone.open(5298)
    :ok = :erpc.call(peer, StandInZone, :open, [5299])

    on_exit(fn ->
      Owner.set_guard(false)
      Placement.reload(maps: [])
      SessionManager.unregister_server(ServerInfo.server_id())
    end)

    for {zone, other, map} <- [{node(), peer, @away}, {peer, node(), @here}] do
      assert_eventually(
        fn ->
          :erpc.call(zone, Owner, :lookup, [map]) == {:remote, other} and
            match?({:ok, _}, :erpc.call(zone, Cluster, :online_zone, [cluster, other]))
        end,
        10_000
      )

      :ok = :erpc.call(zone, Owner, :set_guard, [true])
    end

    %{peer: peer}
  end

  setup :set_mimic_from_context

  setup %{peer: peer} = ctx do
    ZonePeer.use_database(peer)

    character =
      if ctx[:peer_row] do
        # Independent sandboxes: only B holds the character. A authenticates
        # against its own account and sends its position write to B.
        account = insert(:account)

        stub(CharacterPersistence, :update_position, fn id, x, y, map ->
          :erpc.call(peer, CharacterPersistence, :update_position, [id, x, y, map])
        end)

        row = :erpc.call(peer, Repo, :insert!, [build(:prontera_character, zeny: 500)])
        %{row | account_id: account.id}
      else
        insert(:prontera_character, zeny: 500)
      end

    %{account_id: account, id: id} = character

    :ok =
      SessionManager.create_session(account, %{
        username: "mover",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    {:ok, source} =
      PlayerSupervisor.start_player(%{
        entry: :login,
        character: character,
        connection_pid: self()
      })

    on_exit(fn ->
      Process.exit(source, :kill)
      UnitRegistry.unregister_player(id, source)
      StatusStorage.clear_unit_statuses(:player, id)
      SessionManager.end_session(account)
    end)

    assert_eventually(
      fn ->
        match?({:ok, %{pid: ^source}}, :erpc.call(peer, Directory, :whereis, [id])) and
          match?({:ok, _}, :erpc.call(peer, SessionManager, :get_online_user, [account]))
      end,
      5000
    )

    %{source: source, id: id, character: character}
  end

  test "forced seating and standing use the destination area while the player is loading", ctx do
    %{source: source, peer: peer} = ctx
    redirect(source, @away)
    refute MapFlags.get(@away, :nosave)
    :ok = :erpc.call(peer, MapFlags, :set_runtime, [@away, :nosave, true])
    on_exit(fn -> :erpc.call(peer, MapFlags, :clear_map, [@away]) end)
    assert MapFlags.get(@away, :nosave)

    :sys.replace_state(source, fn state ->
      PlayerSession.start_upkeep_ticks()
      state = put_in(state.game_state.stats.progression.learned_skills, %{223 => 1, 422 => 1})
      put_in(state.game_state.stats.current_state.hp, 1)
    end)

    id = ctx.id

    # Both sit one cell from the arriving player's cell and from each other.
    [first, second] =
      for x <- [20, 21] do
        neighbor = System.unique_integer([:positive])
        seated = %{player(source) | character_id: neighbor, x: x, y: 22, action_state: :sitting}
        pid = spawn_link(ZonePeer, :report, [self(), neighbor])
        :ok = :erpc.call(peer, UnitRegistry, :register_player, [seated, pid])
        :ok = :erpc.call(peer, SpatialIndex, :add_player, [neighbor, x, 22, @away])

        on_exit(fn ->
          :erpc.call(peer, SpatialIndex, :remove_player, [neighbor])
          :erpc.call(peer, UnitRegistry, :unregister_player, [neighbor])
          :erpc.call(peer, StatusStorage, :clear_unit_statuses, [:player, neighbor])
        end)

        neighbor
      end

    assert :ok = PlayerSession.apply_status(source, :sc_sitdown_force, duration: 4200)

    assert_receive {^first, {:"$gen_cast", {:send_packet, %DamageDealt{src_id: ^id, type: 2}}}},
                   1000

    # The two seated holders grant each other the bonuses. The player is not there yet.
    for neighbor <- [first, second] do
      assert_receive {^neighbor, {:"$gen_cast", {:action, {:taekwon_rest, :grant}}}}, 1000
      assert protected?(peer, neighbor)
    end

    refute player(source).taekwon_rest
    refute protected?(node(), id)
    refute protected?(peer, id)
    :ok = :erpc.call(peer, SpatialIndex, :remove_player, [second])
    PlayerSession.summon_spirit_sphere(source, 1500)

    assert_receive {^first,
                    {:"$gen_cast", {:send_packet, %SpiritSphereUpdate{unit_id: ^id, count: 1}}}},
                   1000

    assert player(source).action_state == :sitting
    assert_eventually(fn -> player(source).action_state == :idle end, 6000)
    refute StatusStorage.has_status?(:player, ctx.id, :sc_sitdown_force)

    assert_receive {^first,
                    {:"$gen_cast", {:send_packet, %SpiritSphereUpdate{unit_id: ^id, count: 0}}}},
                   1000

    assert_receive {^first, {:"$gen_cast", {:send_packet, %DamageDealt{src_id: ^id, type: 3}}}},
                   1000

    # Standing again, it leaves the one still seated there alone.
    assert_receive {^first, {:"$gen_cast", {:action, {:taekwon_rest, :end}}}}, 1000
    refute protected?(peer, first)
    assert protected?(peer, second)
    assert player(source).stats.current_state.hp > 1
  end

  defp protected?(zone, id),
    do: :erpc.call(zone, StatusStorage, :has_status?, [:player, id, :sc_gangsterparadise])

  test "forced sits survive the move and map load, and the last to end stands the player", ctx do
    %{source: source, peer: peer, id: id} = ctx
    holds = [:sc_sitdown_force, :sc_banana_bomb_sitdown]
    for hold <- holds, do: :ok = PlayerSession.apply_status(source, hold, duration: 60_000)
    args = redirect(source, @away)
    assert player(source).action_state == :sitting

    target = arrive(peer, args)
    assert player(target).pending_map_load
    refute id in :erpc.call(peer, SpatialIndex, :get_players_in_range, [@away, 20, 21, 1])
    on_exit(fn -> :erpc.call(peer, SpatialIndex, :remove_player, [id]) end)
    PlayerSession.deliver_message(target, %MapLoaded{})
    refute player(target).pending_map_load
    assert id in :erpc.call(peer, SpatialIndex, :get_players_in_range, [@away, 20, 21, 1])

    for {hold, posture} <- Enum.zip(holds, [:sitting, :idle]) do
      assert player(target).action_state == :sitting
      :ok = PlayerSession.remove_status(target, hold)
      assert player(target).action_state == posture
    end
  end

  test "a viewer on B is shown an arrived held player seated, and standing after the hold", ctx do
    %{source: source, peer: peer, id: id} = ctx
    :ok = PlayerSession.apply_status(source, :sc_sitdown_force, duration: 60_000)
    target = arrive(peer, redirect(source, @away))
    on_exit(fn -> :erpc.call(peer, SpatialIndex, :remove_player, [id]) end)

    viewer = System.unique_integer([:positive])
    pid = spawn_link(ZonePeer, :report, [self(), viewer])
    observer = %{player(target) | character_id: viewer, action_state: :idle}
    :ok = :erpc.call(peer, UnitRegistry, :register_player, [observer, pid])
    :ok = :erpc.call(peer, SpatialIndex, :add_player, [viewer, 22, 21, @away])

    on_exit(fn ->
      :erpc.call(peer, SpatialIndex, :remove_player, [viewer])
      :erpc.call(peer, UnitRegistry, :unregister_player, [viewer])
    end)

    PlayerSession.deliver_message(target, %MapLoaded{})

    assert_receive {^viewer, {:"$gen_cast", {:visibility, {:player_entered_view, ^id}}}}, 2000
    # The mover's own client is told as well, on the connection it moved with.
    assert_receive {:send, :gameplay, {:damage_dealt, %{src_id: ^id, type: 2}}}, 1000

    session = %SessionState{game_state: observer, connection_pid: self()}

    for sitting? <- [true, false] do
      {:noreply, _} = :erpc.call(peer, VisibilityHandler, :entered_view, [id, session])
      assert_receive {:send, :world, {:unit_spawn, %{gid: ^id, sitting: ^sitting?}}}, 1000
      :ok = PlayerSession.remove_status(target, :sc_sitdown_force)
    end
  end

  test "a bleeding tick kills the player on the way", %{source: source, id: id} do
    redirect(source, @away)
    :ok = PlayerSession.apply_status(source, :sc_bleeding, duration: 30_000)
    assert player(source).stats.current_state.hp in 1..199

    :ok =
      StatusStorage.update_next_tick(
        :player,
        id,
        :sc_bleeding,
        System.monotonic_time(:millisecond)
      )

    :ok = StatusTickManager.force_tick()
    assert_eventually(fn -> player(source).action_state == :dead end, 3000)
    assert player(source).stats.current_state.hp == 0
  end

  @tag :peer_row
  test "each leg spends transit time without restarting a status, its tick or a cooldown", ctx do
    %{peer: peer, source: source, id: id} = ctx
    args = redirect(source, @away)
    :ok = StatusStorage.apply_status(:player, id, :sc_blessing, tick: 30_000, duration: 60_000)
    deadline = System.monotonic_time(:millisecond) + 90_000
    :sys.replace_state(source, &put_in(&1.game_state.skill_cooldowns, %{10 => deadline}))
    target = timed_move(source, peer, args)
    args = redirect(target, @here)
    returned = timed_move(target, node(), args)
    assert {:ok, ^returned} = UnitRegistry.get_player_pid(id)
    assert {:ok, here} = Directory.on_node(id, :erlang, :node, [])
    assert here == node()
    assert %Relay{target: ^target, pending: nil} = :sys.get_state(source)

    assert_eventually(fn ->
      match?(%Relay{target: ^returned, pending: nil}, :sys.get_state(target))
    end)

    PlayerSession.send_packet(source, %ChatNotice{text: "back"})
    assert_receive {:send, _, {:chat_notice, %{text: "back"}}}, 2000
    drain(source, returned)
    refute_received {:send, _, {:chat_notice, %{text: "back"}}}
  end

  test "the source saves after a destination dies before confirming", ctx do
    %{source: source, peer: peer, id: id} = ctx
    args = redirect(source, @away)
    StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5, duration: 60_000)
    ref = Process.monitor(source)
    {target, _gate} = hold_import(peer, args)
    assert status(peer, id) == nil
    assert Repo.get_by(CharacterStatus, char_id: id) == nil
    Process.exit(target, :kill)
    assert_receive {:DOWN, ^ref, :process, ^source, :killed}, 3000
    assert_saved_here(id)
  end

  test "a failed position drain refuses import and saves on the source", ctx do
    %{source: source, peer: peer, id: id} = ctx
    args = redirect(source, @away)
    StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5, duration: 60_000)
    ref = Process.monitor(source)

    stub(CharacterPersistence, :update_position, fn char, x, y, map ->
      if Process.put(:failed_drain, true),
        do: CharacterPersistence.update_position(char, x, y, map, []),
        else: {:error, :failed}
    end)

    target = start_import(peer, args)
    assert PlayerSession.await_import(target) == {:error, :handoff_failed}
    assert_receive {:DOWN, ^ref, :process, ^source, _}, 3000
    assert_saved_here(id)
    assert UnitRegistry.moved_to(id) == nil
  end

  defp assert_saved_here(id) do
    assert %Character{last_x: 20, last_y: 21, last_map: @away} = Repo.get!(Character, id)

    assert %CharacterStatus{val1: 5} =
             Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing")
  end

  @tag :peer_row
  test "takeover sent through the old relay saves only the confirmed session", ctx do
    %{source: source, peer: peer, id: id} = ctx
    args = redirect(source, @away)
    target = arrive(peer, args)
    assert :ok = PlayerSession.apply_status(target, :sc_blessing, val1: 7, duration: 60_000)
    assert_eventually(fn -> match?(%Relay{pending: nil}, :sys.get_state(source)) end)
    old = Process.monitor(source)
    new = Process.monitor(target)
    reject(&CharacterPersistence.update_position/4)
    send(source, {:logout, :taken_over})
    assert_receive {:DOWN, ^new, :process, ^target, :normal}, 4000
    assert_receive {:DOWN, ^old, :process, ^source, :normal}, 4000

    assert %CharacterStatus{val1: 7} =
             :erpc.call(peer, Repo, :get_by!, [
               CharacterStatus,
               [char_id: id, status_type: "sc_blessing"]
             ])

    assert Repo.get_by(CharacterStatus, char_id: id) == nil
  end

  test "a kill after confirmation never resurrects the retired writer", ctx do
    %{source: source, peer: peer, id: id} = ctx
    args = redirect(source, @away)
    StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5, duration: 60_000)
    target = arrive(peer, args)
    assert_eventually(fn -> match?(%Relay{pending: nil}, :sys.get_state(source)) end)
    old = Process.monitor(source)
    Process.exit(target, :kill)
    assert_receive {:DOWN, ^old, :process, ^source, :killed}, 3000
    assert Repo.get_by(CharacterStatus, char_id: id) == nil
    assert UnitRegistry.moved_to(id) == nil
  end

  test "one kill, a GM grant and three chat lines arrive once across a deferred warp", ctx do
    %{peer: peer, source: source, character: character, id: id} = ctx
    coordinator = start_supervised!({Coordinator, map_name: @here})
    {:ok, %{party_id: party}} = PartyManager.create("Travelers", character)
    {:ok, %{guild_id: guild}} = GuildManager.create("Travelers", character)

    on_exit(fn -> GroundItemStore.clear_map(@here) end)

    args = redirect(source, @away)
    before = player(source)

    sender = %SessionState{
      game_state: PlayerState.new(insert(:prontera_character)),
      connection_pid: self()
    }

    PlayerEvents.notify(id, {:progression, {:mob_kill_exp, 2, 1, nil, nil}})
    item = GroundItem.new(501, 2, 150, 150, true, [])
    loot = %{drops: [], map: @here, x: 150, y: 150, mob_level: 1, looted_items: [item]}
    PlayerEvents.notify(id, {:loot, {:mob_killed, loot}})
    assert {:ok, _} = Zeny.execute(["5", character.name], Map.from_struct(sender))
    whisper = %ChatSend{channel: :CHAT_WHISPER, text: "hello", whisper_to: character.name}
    {:noreply, _} = ChatHandler.handle_chat(whisper, sender)
    assert_received {:send, _, {:chat_line, %ChatLine{text: "hello"}}}

    PartyManager.deliver(
      party,
      {:social, {:chat_line, %ChatLine{channel: :CHAT_PARTY, text: "party"}}}
    )

    GuildManager.deliver(
      guild,
      {:social, {:chat_line, %ChatLine{channel: :CHAT_GUILD, text: "guild"}}}
    )

    PlayerSession.warp(source, @away, 30, 31)
    assert player(source).x == 20
    refute_received {:send, _, {:chat_line, _}}
    target = start_import(peer, args)
    assert_receive {:send, :control, {:map_move, %{x: 30, y: 31}}}, 4000
    assert {:ok, {@away, 30, 31}} = PlayerSession.await_import(target)

    # Whatever a session did twice is done, sent or in the coordinator's queue by now.
    drain(source, target)
    :sys.get_state(coordinator)
    assert [%{nameid: 501, amount: 2}] = GroundItemStore.query_in_range(@here, 150, 150, 5)
    after_move = player(target)
    assert {after_move.x, after_move.y} == {30, 31}
    assert after_move.stats.progression.base_exp == before.stats.progression.base_exp + 2
    assert after_move.stats.progression.job_exp == before.stats.progression.job_exp + 1
    assert after_move.zeny == before.zeny + 5

    for {channel, text} <- [CHAT_WHISPER: "hello", CHAT_PARTY: "party", CHAT_GUILD: "guild"] do
      assert_received {:send, _, {:chat_line, %ChatLine{channel: ^channel, text: ^text}}}
    end

    refute_received {:send, _, {:chat_line, _}}
    refute_received {:send, _, {:map_move, _}}
    PartyManager.disband(party, "done")
    GuildManager.disband(guild, "done")
  end

  test "an invitee answers the old pid after the inviter has moved", ctx do
    %{peer: peer, source: source, character: character} = ctx
    {:ok, %{party_id: party}} = PartyManager.create("Visitors", character)
    guest = insert(:prontera_character)

    session =
      ZonePeer.start_session(node(), %SessionState{
        game_state: PlayerState.new(guest),
        connection_pid: self()
      })

    on_exit(fn ->
      Process.exit(session, :kill)
      UnitRegistry.unregister_player(guest.id, session)
    end)

    assert_eventually(fn -> match?({:ok, %{pid: ^session}}, Directory.whereis(guest.id)) end)
    :sys.suspend(session)
    request = %PartyInviteRequest{target_char_id: guest.id}

    :sys.replace_state(source, fn state ->
      {:noreply, state} = PartyHandler.handle_invite_request(request, state)
      state
    end)

    args = redirect(source, @away)
    target = arrive(peer, args)
    assert map_size(:sys.get_state(target).social_requests) == 1
    :sys.resume(session)
    assert_receive {:send, _, {:party_invite_notify, %{party_id: ^party}}}, 2000
    assert_receive {:send, _, {:party_action_result, %PartyActionResult{success: true}}}, 2000
    assert :sys.get_state(target).social_requests == %{}
    drain(source, target)
    refute_received {:send, _, {:party_action_result, _}}
    PartyManager.disband(party, "done")
  end

  test "a queued upkeep charge follows only its own generation, and an overdue timer fires once",
       ctx do
    %{source: source, peer: peer, id: id} = ctx
    args = redirect(source, @away)
    :ok = StatusStorage.apply_status(:player, id, :sc_cloaking, duration: 60_000)
    stale = StatusStorage.get_status(:player, id, :sc_cloaking).generation
    :ok = StatusStorage.apply_status(:player, id, :sc_cloaking, duration: 60_000)
    generation = StatusStorage.get_status(:player, id, :sc_cloaking).generation
    sp = player(source).stats.current_state.sp

    :sys.replace_state(source, fn state ->
      SessionTimers.send_after({:send, :world, {:chat_notice, %ChatNotice{text: "due"}}}, 500)
      state
    end)

    {target, gate} = hold_import(peer, args)
    PlayerSession.pay_status_upkeep(source, :sc_cloaking, stale, 1)
    PlayerSession.pay_status_upkeep(source, :sc_cloaking, generation, 2)
    :sys.get_state(source)

    assert [%{state: :armed, due_at: due, handle: timer}] =
             Enum.filter(
               :sys.get_state(source).pending.timers,
               &match?({:send, :world, {:chat_notice, %{text: "due"}}}, &1.msg)
             )

    assert_eventually(fn -> System.monotonic_time(:millisecond) > due end, 2000)
    send(gate, :release)
    assert {:ok, _} = PlayerSession.await_import(target)
    assert_receive {:send, _, {:chat_notice, %{text: "due"}}}, 1000

    # Neither session still holds the timer, and nothing is left in their queues.
    for session <- [source, target], do: refute(read_session_timer(session, timer))
    drain(source, target)
    assert player(target).stats.current_state.sp == sp - 2
    refute_received {:send, _, {:chat_notice, %{text: "due"}}}
  end

  @tag :peer_row
  test "an uncertain clock refuses only the return move before pulling", %{
    source: source,
    peer: peer,
    id: id
  } do
    target = arrive(peer, redirect(source, @away))
    returning = redirect(target, @here)
    original = :sys.get_state(target).handoff
    test = self()

    stub(Handoff.Time, :measure, fn ^peer ->
      # Feed the real estimator five 40 ms round trips.
      clock = fn ->
        at = Process.get(:sample_us, 0)
        Process.put(:sample_us, at + 40_000)
        at
      end

      read = fn zone, _timeout ->
        send(test, :sampled)
        :erpc.call(zone, System, :monotonic_time, [:microsecond])
      end

      Handoff.Time.measure(peer, read, clock)
    end)

    {:ok, rejected} = PlayerSupervisor.start_player(returning)
    assert PlayerSession.await_import(rejected) == {:error, :handoff_failed}
    for _ <- 1..5, do: assert_received(:sampled)
    assert :sys.get_state(target).handoff == original
    assert {:ok, ^target} = :erpc.call(peer, UnitRegistry, :get_player_pid, [id])
    assert :erpc.call(peer, StandInZone, :halted, []) == nil
    assert :erpc.call(peer, Owner, :local?, [@away])
    assert Owner.local?(@here)
  end

  test "a stale directory still routes a script to B and its attached label home to A", ctx do
    %{peer: peer, source: source, id: id} = ctx
    TestProbe.register!(:handoff_script_probe)
    NpcRegistry.reload([@npc])

    :ok =
      :erpc.call(peer, :persistent_term, :put, [NpcRegistry, :persistent_term.get(NpcRegistry)])

    [{@npc, placement}] = NpcRegistry.entries()
    gid = NpcRegistry.entity_id(placement)
    NpcSession.ensure_started(gid)

    on_exit(fn ->
      NpcSession.stop(gid)
      :persistent_term.erase(NpcRegistry)
      :erpc.call(peer, :persistent_term, :erase, [NpcRegistry])
    end)

    script = Factory.build(:script_ctx, game_state: player(source), session_pid: source)
    {:ok, old} = Directory.whereis(id)
    args = redirect(source, @away)
    # The label is due a minute from now, so it cannot fire during the move.
    :ok = NpcSession.set_timer(gid, -60_000)
    :ok = NpcSession.start_timer(gid, id)
    assert %{npc_timer: %{timer: timer}} = :sys.get_state(source)
    target = arrive(peer, args)
    refute read_session_timer(source, timer)
    assert %{npc_timer: %{timer: ^timer}} = :sys.get_state(target)
    remaining = read_session_timer(target, timer)
    assert is_integer(remaining) and remaining > 0
    entry = :sys.get_state(target).directory_entry
    # Keep the new anchor, but publish the pre-transfer route until the next update.
    {:ok, current} = Directory.whereis(id)
    assert current.pid == target
    {:ok, _} = Entry.replace(entry, old)
    assert_eventually(fn -> Directory.whereis(id) == {:ok, old} end)
    assert {:ok, ^peer} = Directory.on_node(id, :erlang, :node, [])
    assert Dsl.sc_start(script, :sc_blessing, 60_000, 8) == script
    assert status(node(), id) == nil
    assert %{val1: 8} = status(peer, id)
    PlayerEvents.notify(id, {:social, {:chat_line, %ChatLine{text: "stale"}}})
    assert_receive {:send, _, {:chat_line, %ChatLine{text: "stale"}}}, 1000
    {:ok, _} = Entry.replace(entry, current)
    here = node()
    refute_received {:fired, _, _, _}
    # What the native timer sends when it is due.
    send(target, {SessionTimers, timer})
    assert_receive {:fired, ^here, ^target, elapsed}, 3000
    assert elapsed >= 1000
    assert :sys.get_state(target).npc_timer == nil
    refute read_session_timer(target, timer)
    drain(source, target)
    refute_received {:fired, _, _, _}
    refute_received {:send, _, {:chat_line, %ChatLine{text: "stale"}}}
  end

  test "the imported shop and both companions have only destination owners", ctx do
    %{peer: peer, source: source, id: id} = ctx
    args = redirect(source, @away)
    pet = System.unique_integer([:positive]) + 60_000_000
    hom = pet + 1
    shop = %{title: "Apples", shop_id: "travel", items: []}
    :ok = Shops.put(id, source, shop)

    for {type, gid} <- [pet: pet, homunculus: hom] do
      assert UnitRegistry.claim_unit_id(gid, type)
      :ok = StatusStorage.apply_status(type, gid, :sc_blessing, caster_id: pet, duration: 60_000)
    end

    companion =
      Factory.build(:homunculus_state,
        world_gid: hom,
        owner_character_id: id,
        owner_session_pid: source,
        lifecycle: :active
      )

    row = build(:pet, id: pet)

    :sys.replace_state(source, fn state ->
      %{
        state
        | game_state: %{state.game_state | vending_shop: shop},
          homunculus: companion,
          pet: %{PetState.from_row(row, state.game_state) | world_gid: pet}
      }
    end)

    target = arrive(peer, args)
    assert Shops.get(id) == :error
    table = :erpc.call(peer, EtsTable, :table_for, [:vending_registry])
    assert [{^id, {^target, ^shop}}] = :erpc.call(peer, :ets, :lookup, [table, id])
    state = :sys.get_state(target)
    assert state.homunculus.owner_session_pid == target
    fresh_pet = state.pet.world_gid

    for {type, old, fresh} <- [
          {:pet, pet, fresh_pet},
          {:homunculus, hom, state.homunculus.world_gid}
        ] do
      refute UnitRegistry.unit_id_exists?(old)
      assert StatusStorage.get_unit_statuses(type, old) == []
      refute fresh in [pet, hom]
      assert {:ok, ^type} = :erpc.call(peer, UnitRegistry, :unit_type_for, [fresh])

      assert %{source_id: ^fresh_pet} =
               :erpc.call(peer, StatusStorage, :get_status, [type, fresh, :sc_blessing])

      :erpc.call(peer, StatusStorage, :clear_unit_statuses, [type, fresh])
      :erpc.call(peer, UnitRegistry, :release_unit_id, [fresh, type])
    end

    :erpc.call(peer, Shops, :remove, [id])
  end

  test "the imported session re-registers after its entry host disappears", ctx do
    %{peer: peer, source: source, id: id} = ctx
    host = ZonePeer.start(cluster_id: "entry_host", maps: ["standby"])
    {:ok, identity} = Directory.whereis(id)
    key = {:player, ServerInfo.cluster_id(), id}
    opts = [key: key, value: identity, anchor: source]

    # Wait for the old registration and its removal on every replica before
    # rehoming it. Otherwise a late tombstone can erase the fixture itself.
    old = :sys.get_state(source).directory_entry
    replicas = [node(), peer, host]
    await_entry(replicas, key, [{old, identity}])

    :sys.replace_state(source, fn state ->
      Process.demonitor(state.directory_monitor_ref, [:flush])
      GenServer.stop(state.directory_entry)
      state
    end)

    await_entry(replicas, key, [])

    %{directory_entry: entry} =
      :sys.replace_state(source, fn state ->
        {:ok, replacement} =
          :erpc.call(host, DynamicSupervisor, :start_child, [
            Cluster.owner_supervisor(),
            {Entry, opts}
          ])

        %{
          state
          | directory_entry: replacement,
            directory_monitor_ref: Process.monitor(replacement)
        }
      end)

    assert node(entry) == host

    await_entry(replicas, key, [{entry, identity}])

    target = arrive(peer, redirect(source, @away))
    assert :sys.get_state(target).directory_entry == entry
    lost = Process.monitor(entry)
    :ok = :erpc.cast(host, :init, :stop, [])
    assert_receive {:DOWN, ^lost, :process, ^entry, _}, 5000

    assert_eventually(
      fn ->
        new = :sys.get_state(target).directory_entry

        new != entry and node(new) == peer and
          match?([{^new, %{pid: ^target}}], Horde.Registry.lookup(Cluster.registry(), key))
      end,
      10_000
    )

    PlayerEvents.notify(id, {:social, {:chat_line, %ChatLine{text: "recovered"}}})
    assert_receive {:send, _, {:chat_line, %{text: "recovered"}}}, 2000
  end

  defp await_entry(replicas, key, expected) do
    assert_eventually(
      fn ->
        Enum.all?(replicas, fn zone ->
          :erpc.call(zone, Horde.Registry, :lookup, [Cluster.registry(), key]) == expected
        end)
      end,
      10_000
    )
  end

  defp arrive(peer, args) do
    target = start_import(peer, args)
    assert {:ok, {@away, 20, 21}} = PlayerSession.await_import(target)
    target
  end

  # A marker crosses every queue a second copy could still wait in: the old
  # session's, its way to the new one, and the new one's own.
  defp drain(source, target) do
    for session <- [source, target] do
      marker = inspect(make_ref())
      PlayerSession.send_packet(session, %ChatNotice{text: marker})
      assert_receive {:send, _, {:chat_notice, %{text: ^marker}}}, 2000
    end
  end

  # Stop S2 inside its synchronous pull, then let S1 give up the row and reply.
  defp hold_import(destination, %{handoff: %{from: source}} = args) do
    :sys.suspend(source)
    target = start_import(destination, args)

    gate =
      try do
        assert_eventually(fn -> pulling?(source, target) end, 3000)
        gate = Node.spawn_link(destination, @barrier, :hold, [target, self()])
        assert_receive {:held, ^target}, 2000
        gate
      after
        :sys.resume(source)
      end

    assert %Relay{pending: %Handoff.Export{}, target: ^target} = :sys.get_state(source)
    {target, gate}
  end

  defp pulling?(source, target) do
    {:messages, messages} = :erpc.call(node(source), Process, :info, [source, :messages])
    Enum.any?(messages, &match?({:"$gen_call", _, {:handoff_export, ^target}}, &1))
  end

  defp timed_move(source, destination, %{char_id: id} = args) do
    old = status(node(source), id)
    cooldown = player(source).skill_cooldowns[10]
    from = now(node(source))
    # The export is on its way: only the arriving copy can count this time.
    {target, gate} = hold_import(destination, args)
    exported = now(node(source))
    assert_eventually(fn -> now(node(source)) - exported >= 100 end)
    send(gate, :release)

    assert {:ok, {map, 20, 21}} = PlayerSession.await_import(target)
    assert map == args.handoff.map
    fresh = status(destination, id)
    # Compare remaining time at the same instant, independently of the importer.
    before = now(node(source))
    there = now(destination)
    after_read = now(node(source))
    assert after_read - before < 20
    elapsed = div(before + after_read, 2) - from
    assert abs(there - before) > 100
    assert fresh.tick == 30_000
    assert fresh.expires_at - fresh.started_at == 60_000
    assert_in_delta fresh.expires_at - there, old.expires_at - from - elapsed, 20
    assert_in_delta fresh.next_tick_at - there, old.next_tick_at - from - elapsed, 20
    assert_in_delta player(target).skill_cooldowns[10] - there, cooldown - from - elapsed, 20
    target
  end

  defp now(zone), do: :erpc.call(zone, System, :monotonic_time, [:millisecond])

  defp status(zone, id),
    do: :erpc.call(zone, StatusStorage, :get_status, [:player, id, :sc_blessing])

  defp start_import(zone, args) do
    {:ok, target} = :erpc.call(zone, GenServer, :start, [PlayerSession, args])

    on_exit(fn ->
      Process.exit(target, :shutdown)
      :erpc.call(zone, UnitRegistry, :unregister_player, [args.char_id, target])
      :erpc.call(zone, StatusStorage, :clear_unit_statuses, [:player, args.char_id])
    end)

    target
  end

  defp player(pid), do: :sys.get_state(pid).game_state

  defp redirect(source, map) do
    PlayerSession.warp(source, map, 20, 21)

    assert_receive {:send, :control, {:zone_server_info, %{map_name: ^map, auth_token: token}}},
                   3000

    assert_receive :session_moved
    %{account_id: account, character_id: id} = player(source)

    assert {:handoff, %{from: ^source} = meta} =
             SessionManager.consume_zone_token(account, id, token)

    %{handoff: meta, char_id: id, connection_pid: self()}
  end
end
