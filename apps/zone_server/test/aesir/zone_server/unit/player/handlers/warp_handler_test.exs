defmodule Aesir.ZoneServer.Unit.Player.Handlers.WarpHandlerTest do
  use ExUnit.Case, async: false
  import Aesir.TestEtsSetup
  import Aesir.TestWait
  import Mimic

  alias Aesir.Commons.ClusterTestHelper
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.MapMove
  alias Aesir.Net.UnequipResult
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Guild.Storage.Lock
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Party.Manager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Lifecycle.Event
  alias Aesir.ZoneServer.Unit.Pet.PetState
  alias Aesir.ZoneServer.Unit.Pet.StateCommit, as: PetStateCommit
  alias Aesir.ZoneServer.Unit.Player.GuildSync
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionState.PendingSkillTextInput
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  setup do
    for map_name <- ["geffen", "prontera"] do
      :ets.insert(EtsTable.table_for(:map_cache), {map_name, MapData.new(map_name, 300, 300)})
    end

    :ok
  end

  defp state do
    game_state = %PlayerState{
      character_id: 1000,
      account_id: 2000,
      character_name: "Gm",
      sex: "M",
      map_name: "prontera",
      x: 150,
      y: 150,
      dir: 0,
      action_state: :moving,
      movement_state: :moving,
      movement_intent: :combat,
      walk_path: [{151, 151}, {152, 152}],
      combat_target_id: 42,
      stats: %Stats{
        progression: %PlayerProgression{job_id: 0, base_level: 1},
        current_state: %CurrentState{hp: 100, sp: 50, ap: 0},
        derived_stats: %DerivedStats{max_hp: 100, max_sp: 50, max_ap: 0}
      },
      view_range: 14,
      visible_players: MapSet.new([2001]),
      visible_mobs: MapSet.new([9001]),
      last_visibility_cell: {18, 18}
    }

    %SessionState{game_state: game_state, connection_pid: self()}
  end

  defp menu_state do
    %{
      state()
      | pending_skill_menu: %{
          skill_id: 380,
          kind: :SKILLS,
          entry_ids: [11],
          level: 1
        }
    }
  end

  defp stub_teardown do
    stub(SpatialIndex, :get_visible_players, fn 1000 -> [2001] end)
    stub(SpatialIndex, :remove_player, fn 1000 -> :ok end)
    stub(SpatialIndex, :clear_visibility, fn 1000 -> :ok end)
    stub(Broadcast, :subscribe_mob_despawns, fn _map -> :ok end)
    stub(Broadcast, :unsubscribe_mob_despawns, fn _map -> :ok end)
    stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)
  end

  test "only a cross-map warp without the Super Novice link takes off link-only gear" do
    stub_teardown()
    stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

    {:ok, job_id} = AvailableJobs.job_name_to_id(:super_novice)

    base =
      Stats.from_character(%Character{
        class: job_id,
        base_level: 90,
        job_level: 1,
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1
      })

    hat = %InventoryItem{id: 1, nameid: 5027, amount: 1, identify: 1, equip: 256}
    base_int = Stats.get_effective_stat(Calculator.calculate_stats(base, 1000, []), :int)
    worn = Calculator.calculate_stats(base, 1000, [hat])
    assert Stats.get_effective_stat(worn, :int) == base_int + 2

    state = state()
    player = %{state.game_state | stats: worn, inventory: %{0 => hat}}
    :ok = UnitRegistry.register_player(player, self())

    assert :ok =
             StatusInterpreter.apply_status(:player, 1000, :sc_spirit,
               duration: 150_000,
               val1: 1,
               val2: SoulLink.skill_id(:super_novice)
             )

    assert {:ok, linked} = WarpHandler.warp(%{state | game_state: player}, "geffen", 100, 120)
    assert linked.game_state.inventory[0].equip == 256
    assert SoulLink.held?({:player, 1000}, :super_novice)
    assert :ok = StatusInterpreter.remove_status(:player, 1000, :sc_spirit)

    assert {:ok, local} = WarpHandler.warp(linked, "geffen", 110, 120)
    assert local.game_state.inventory[0].equip == 256

    stub(InventoryOps, :unequip_many, fn 1000, inventory, [0] ->
      {:ok, put_in(inventory[0].equip, 0)}
    end)

    assert {:ok, crossed} = WarpHandler.warp(local, "prontera", 100, 120)
    assert crossed.game_state.inventory[0].equip == 0
    assert Stats.get_effective_stat(crossed.game_state.stats, :int) == base_int

    {:messages, messages} = Process.info(self(), :messages)

    packets =
      Enum.filter(messages, fn
        {:send, :gameplay, {:unequip_result, _}} -> true
        {:send, :control, {:map_move, %MapMove{map_name: "prontera"}}} -> true
        _ -> false
      end)

    assert [
             {:send, :gameplay,
              {:unequip_result, %UnequipResult{index: 2, wear_location: 256, result: 0}}},
             {:send, :control, {:map_move, %MapMove{map_name: "prontera", x: 100, y: 120}}}
           ] = packets
  end

  describe "warp/4 validation" do
    test "unknown destination map returns :map_not_found and leaves the session untouched" do
      reject(&SpatialIndex.remove_player/1)

      before = state()
      assert {:error, :map_not_found, ^before} = WarpHandler.warp(before, "nowhere", 100, 120)
      refute_received {:send, :control, {:map_move, _}}
    end

    test "a warp to a map that runs on another node is refused and the player stays" do
      elsewhere = "warp_elsewhere"
      :ets.insert(EtsTable.table_for(:map_cache), {elsewhere, MapData.new(elsewhere, 300, 300)})
      on_exit(fn -> Placement.reload(maps: []) end)
      Placement.reload(config: [zones: %{"elsewhere" => [elsewhere]}])
      reject(&SpatialIndex.remove_player/1)

      before = state()
      assert {:error, :map_unavailable, ^before} = WarpHandler.warp(before, elsewhere, 100, 120)
      refute_received {:send, :control, {:map_move, _}}
    end

    test "a warp within the player's map does not ask where the map runs" do
      stub_teardown()
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)
      elsewhere = "warp_elsewhere"
      :ets.insert(EtsTable.table_for(:map_cache), {elsewhere, MapData.new(elsewhere, 300, 300)})
      on_exit(fn -> Placement.reload(maps: []) end)
      Placement.reload(config: [zones: %{"elsewhere" => [elsewhere]}])
      state = state()
      state = %{state | game_state: %{state.game_state | map_name: elsewhere}}

      assert {:ok, warped} = WarpHandler.warp(state, elsewhere, 100, 120)
      assert {warped.game_state.x, warped.game_state.y} == {100, 120}
    end
  end

  describe "warp/4 guild castle regeneration" do
    setup do
      stub_teardown()
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      :ets.insert(
        EtsTable.table_for(:map_cache),
        {"aldeg_cas01", MapData.new("aldeg_cas01", 300, 300)}
      )

      :ok = CastleStore.init()
      {:ok, castle} = CastleDb.by_map("aldeg_cas01")
      :ok = CastleStore.hydrate(%{castle.id => castle_row(10)})
      %{castle: castle}
    end

    defp castle_row(guild_id),
      do: %{guild_id: guild_id, economy: 0, defense: 0, invested_economy: 0, invested_defense: 0}

    defp guild_member(map_name, castle_regen_map) do
      state = state()

      %{
        state
        | game_state: %{state.game_state | guild_id: 10, map_name: map_name},
          castle_regen_map: castle_regen_map
      }
    end

    @tag :capture_log
    test "warping into a castle the guild owns grants the bonus" do
      assert {:ok, updated} =
               WarpHandler.warp(guild_member("prontera", nil), "aldeg_cas01", 100, 120)

      assert updated.castle_regen_map == "aldeg_cas01"
    end

    @tag :capture_log
    test "warping out of the castle loses the bonus" do
      member = guild_member("aldeg_cas01", "aldeg_cas01")

      assert {:ok, updated} = WarpHandler.warp(member, "geffen", 100, 120)
      assert updated.castle_regen_map == nil
    end

    test "a same-map warp keeps the bonus even after the castle changed hands", %{castle: castle} do
      :ok = CastleStore.hydrate(%{castle.id => castle_row(20)})
      member = guild_member("aldeg_cas01", "aldeg_cas01")

      assert {:ok, updated} = WarpHandler.warp(member, "aldeg_cas01", 100, 120)
      assert updated.castle_regen_map == "aldeg_cas01"
    end

    test "a same-map warp on a non-castle map grants nothing" do
      assert {:ok, updated} =
               WarpHandler.warp(guild_member("prontera", nil), "prontera", 100, 120)

      assert updated.castle_regen_map == nil
    end

    @tag :capture_log
    test "a gvg_castle map without a castle row leaves castle_regen? false" do
      stub(CastleDb, :by_map, fn "aldeg_cas01" -> :error end)

      assert {:ok, updated} =
               WarpHandler.warp(guild_member("prontera", nil), "aldeg_cas01", 100, 120)

      assert updated.castle_regen_map == nil
    end
  end

  describe "warp/4 pending skill menu" do
    setup do
      stub_teardown()
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)
      :ok
    end

    test "a cross-map warp clears the pending skill menu" do
      assert {:ok, new_state} = WarpHandler.warp(menu_state(), "geffen", 100, 120)
      assert new_state.pending_skill_menu == nil
    end

    # The reference clears the pending skill menu when warping a player,
    # regardless of destination map, so a same-map teleport invalidates it too.
    test "a same-map warp clears the pending skill menu" do
      assert {:ok, new_state} = WarpHandler.warp(menu_state(), "prontera", 100, 120)
      assert new_state.pending_skill_menu == nil
    end

    test "a warp clears pending skill text and cancels its timer" do
      timer_ref = Process.send_after(self(), :skill_text_timeout, 60_000)

      pending = %PendingSkillTextInput{
        request_id: 42,
        skill_id: 9_001,
        level: 1,
        target: {:ground, 151, 150},
        timer_ref: timer_ref
      }

      assert {:ok, new_state} =
               WarpHandler.warp(
                 %{state() | pending_skill_text_input: pending},
                 "geffen",
                 100,
                 120
               )

      assert new_state.pending_skill_text_input == nil
      assert Process.read_timer(timer_ref) == false
    end

    # An item script's `warp` runs inline on the owning session through
    # `Script.Dsl.warp/4`; the session it hands this handler is the real one.
    test "an item-script warp moves the session and sends MapMove" do
      ctx = Dsl.warp(Ctx.from_session(state(), {:item, 602}), "geffen", 100, 120)

      assert %SessionState{game_state: %{map_name: "geffen"}} = ctx.session_state
      assert ctx.game_state.map_name == "geffen"
      assert_received {:send, :control, {:map_move, %MapMove{map_name: "geffen"}}}
    end

    test "an item-script warp carries the pet to the destination" do
      pet = %PetState{
        pet_id: 9,
        owner_char_id: 1000,
        owner_account_id: 2000,
        class_id: 1002,
        mob_db_id: 1002,
        name: "Poring",
        level: 1,
        egg_id: 9001,
        intimate: 250,
        hungry: 100,
        map_name: "prontera",
        x: 151,
        y: 150
      }

      stub(UnitRegistry, :update_unit_state, fn type, id, unit ->
        call_original(UnitRegistry, :update_unit_state, [type, id, unit])
      end)

      owner =
        put_in(
          state().game_state.stats,
          Stats.from_character(%Character{
            class: 0,
            base_level: 1,
            job_level: 1,
            str: 1,
            agi: 1,
            vit: 1,
            int: 1,
            dex: 1,
            luk: 1
          })
        )

      {:ok, state} = PetStateCommit.spawn(owner, pet)
      gid = state.pet.world_gid

      ctx = Dsl.warp(Ctx.from_session(state, {:item, 602}), "geffen", 100, 120)

      assert %PetState{world_gid: ^gid, map_name: "geffen", x: 100, y: 120} =
               ctx.session_state.pet

      assert {:error, :not_found} = SpatialIndex.get_unit_position(:pet, gid)
    end
  end

  describe "warp/4 destination walkable fallback" do
    setup do
      stub_teardown()
      :ok
    end

    test "blocked destination with a walkable neighbour at radius 1 rewrites to it and succeeds" do
      for x <- 99..101, y <- 119..121, {x, y} != {101, 120} do
        :ok = Cell.put("geffen", x, y, :test_blocker, x * 1_000 + y + 1, blocks_movement: true)
      end

      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      state = %{
        state()
        | game_state: %{state().game_state | visible_skill_units: MapSet.new([77])}
      }

      assert {:ok, %{game_state: gs}} = WarpHandler.warp(state, "geffen", 100, 120)

      assert gs.x == 101
      assert gs.y == 120

      assert_received {:send, :control, {:map_move, %MapMove{map_name: "geffen", x: 101, y: 120}}}
    end

    test "blocked destination with a walkable neighbour at radius 5 (search edge) rewrites and succeeds" do
      for x <- 95..105, y <- 115..125, {x, y} != {105, 125} do
        :ok = Cell.put("geffen", x, y, :test_blocker, x * 1_000 + y + 1, blocks_movement: true)
      end

      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      assert {:ok, %{game_state: gs}} = WarpHandler.warp(state(), "geffen", 100, 120)

      assert gs.x == 105
      assert gs.y == 125

      assert_received {:send, :control, {:map_move, %MapMove{map_name: "geffen", x: 105, y: 125}}}
    end

    test "destination blocked beyond radius 5 falls back to the requested cell and succeeds" do
      for x <- 95..105, y <- 115..125 do
        :ok = Cell.put("geffen", x, y, :test_blocker, x * 1_000 + y + 1, blocks_movement: true)
      end

      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      assert {:ok, %{game_state: gs}} = WarpHandler.warp(state(), "geffen", 100, 120)

      assert gs.x == 100
      assert gs.y == 120

      assert_received {:send, :control, {:map_move, %MapMove{map_name: "geffen", x: 100, y: 120}}}
    end

    test "walkable destination is unchanged — fallback search is not invoked" do
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      assert {:ok, %{game_state: gs}} = WarpHandler.warp(state(), "geffen", 100, 120)

      assert gs.x == 100
      assert gs.y == 120
    end
  end

  describe "warp/4 success" do
    setup do
      stub_teardown()
      :ok
    end

    test "vanishes the player for observers with the teleport reason" do
      expect(Broadcast, :to_players, fn visible, %UnitDespawn{gid: 1000, reason: reason}, opts ->
        send(self(), {:vanished, visible, reason, opts})
        :ok
      end)

      assert {:ok, _new_state} = WarpHandler.warp(state(), "geffen", 100, 120)

      assert_received {:vanished, [2001], reason, opts}
      assert reason == DespawnReason.teleport()
      assert opts[:exclude_id] == 1000
    end

    test "publishes exactly one normalized cross-map lifecycle event" do
      :ok = Lifecycle.subscribe()
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      assert {:ok, _new_state} = WarpHandler.warp(state(), "geffen", 100, 120)

      assert_receive {:unit_lifecycle,
                      %Event{
                        unit_type: :player,
                        unit_id: 1000,
                        reason: :warp,
                        old_map: "prontera",
                        new_map: "geffen"
                      } = event}

      refute_receive {:unit_lifecycle, ^event}
    end

    test "relocates the player and resets transient movement/combat/visibility state" do
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      assert {:ok, %{game_state: gs}} = WarpHandler.warp(state(), "geffen", 100, 120)

      assert gs.map_name == "geffen"
      assert gs.x == 100
      assert gs.y == 120
      assert gs.pending_map_load == :warp
      assert gs.action_state == :idle
      assert gs.walk_path == []
      assert gs.movement_state == :standing
      assert gs.combat_target_id == nil
      assert gs.visible_players == MapSet.new()
      assert gs.visible_mobs == MapSet.new()
      assert gs.visible_skill_units == MapSet.new()
      assert gs.last_visibility_cell == nil
    end

    test "a player warped before its first map load is still logging in" do
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)
      logging_in = put_in(state().game_state.pending_map_load, :login)

      assert {:ok, %{game_state: gs}} = WarpHandler.warp(logging_in, "geffen", 100, 120)

      assert {gs.map_name, gs.x, gs.y} == {"geffen", 100, 120}
      assert gs.pending_map_load == :login
    end

    test "publishes one complete party member delta for the destination map" do
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)
      reject(&Manager.push_map_change/3)

      stats = %Stats{
        progression: %PlayerProgression{job_id: 4054, base_level: 175},
        current_state: %CurrentState{hp: 8_000, sp: 900, ap: 120},
        derived_stats: %DerivedStats{max_hp: 9_000, max_sp: 1_200, max_ap: 200}
      }

      state = state()
      game_state = %{state.game_state | party_id: 7, stats: stats}

      expect(Manager, :sync_member, fn 7, 1000, member ->
        assert member == %Member{
                 char_id: 1000,
                 account_id: 2000,
                 name: "Gm",
                 job_id: 4054,
                 base_level: 175,
                 hp: 8_000,
                 max_hp: 9_000,
                 sp: 900,
                 max_sp: 1_200,
                 ap: 120,
                 max_ap: 200,
                 online: true,
                 map_name: "geffen"
               }

        {:ok, %{}}
      end)

      assert {:ok, %{game_state: %{map_name: "geffen"}}} =
               WarpHandler.warp(%{state | game_state: game_state}, "geffen", 100, 120)
    end

    test "swaps the per-map mob-despawn subscription" do
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      expect(Broadcast, :unsubscribe_mob_despawns, fn "prontera" -> :ok end)
      expect(Broadcast, :subscribe_mob_despawns, fn "geffen" -> :ok end)

      assert {:ok, _} = WarpHandler.warp(state(), "geffen", 100, 120)
    end

    test "sends a MapMove on the control channel" do
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      assert {:ok, _} = WarpHandler.warp(state(), "geffen", 100, 120)

      assert_received {:send, :control, {:map_move, %MapMove{map_name: "geffen", x: 100, y: 120}}}
    end

    test "strips a .gat suffix from the destination map name" do
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      assert {:ok, %{game_state: gs}} = WarpHandler.warp(state(), "geffen.gat", 100, 120)

      assert gs.map_name == "geffen"
      assert_received {:send, :control, {:map_move, %MapMove{map_name: "geffen"}}}
    end
  end

  describe "warp/4 storage window" do
    setup do
      stub_teardown()
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)
      :ok
    end

    defp state_with_storage(storage) do
      base = state()
      %{base | game_state: %{base.game_state | storage: storage}}
    end

    defp state_with_guild_storage do
      ClusterTestHelper.clear_all()
      on_exit(&ClusterTestHelper.clear_all/0)
      stub(GuildSync, :sync, fn _previous, _next -> :ok end)

      base = state()
      guild_id = 42
      assert :ok = Lock.claim(guild_id, base.game_state.character_id, self())

      %{
        base
        | game_state: %{base.game_state | guild_id: guild_id, guild_storage: %{}},
          guild_storage_ctx: %{
            guild_id: guild_id,
            char_id: base.game_state.character_id,
            session_pid: self(),
            capacity: 200
          }
      }
    end

    test "cross-map warp force-closes an open storage window" do
      storage = %{0 => :placeholder}

      assert {:ok, %{game_state: gs}} =
               WarpHandler.warp(state_with_storage(storage), "geffen", 100, 120)

      assert gs.storage == nil
    end

    test "same-map warp leaves an open storage window untouched" do
      storage = %{0 => :placeholder}

      assert {:ok, %{game_state: gs}} =
               WarpHandler.warp(state_with_storage(storage), "prontera", 100, 120)

      assert gs.storage == storage
    end

    test "cross-map warp force-closes guild storage and frees its claim" do
      state = state_with_guild_storage()
      guild_id = state.guild_storage_ctx.guild_id

      assert {:ok, updated} = WarpHandler.warp(state, "geffen", 100, 120)

      assert updated.game_state.guild_storage == nil
      assert updated.guild_storage_ctx == nil

      next_holder = spawn(fn -> receive do: (:stop -> :ok) end)
      on_exit(fn -> if Process.alive?(next_holder), do: Process.exit(next_holder, :kill) end)
      assert_eventually(fn -> Lock.claim(guild_id, 2_000, next_holder) == :ok end)
    end

    test "cross-map item-script warp force-closes guild storage and frees its claim" do
      state = state_with_guild_storage()
      guild_id = state.guild_storage_ctx.guild_id

      ctx = Dsl.warp(Ctx.from_session(state, {:item, 602}), "geffen", 100, 120)
      assert ctx.session_state.game_state.guild_storage == nil

      next_holder = spawn(fn -> receive do: (:stop -> :ok) end)
      on_exit(fn -> if Process.alive?(next_holder), do: Process.exit(next_holder, :kill) end)
      assert_eventually(fn -> Lock.claim(guild_id, 2_000, next_holder) == :ok end)
    end

    test "cross-map item-script warp accepts partial session state" do
      state = Map.take(state_with_storage(%{0 => :placeholder}), [:game_state, :connection_pid])

      ctx = Dsl.warp(Ctx.from_session(state, {:item, 602}), "geffen", 100, 120)

      assert %{map_name: "geffen", storage: nil} = ctx.session_state.game_state
    end

    test "cross-map item-script warp force-closes personal storage" do
      state = state_with_storage(%{0 => :placeholder})

      ctx = Dsl.warp(Ctx.from_session(state, {:item, 602}), "geffen", 100, 120)
      assert ctx.session_state.game_state.storage == nil
    end

    test "same-map warp leaves guild storage and its claim open" do
      state = state_with_guild_storage()
      guild_id = state.guild_storage_ctx.guild_id

      assert {:ok, updated} = WarpHandler.warp(state, "prontera", 100, 120)

      assert updated.game_state.guild_storage == %{}
      assert updated.guild_storage_ctx == state.guild_storage_ctx
      assert Lock.held_by?(guild_id, self())
    end

    test "same-map warp does not publish a map transition" do
      :ok = Lifecycle.subscribe()

      assert {:ok, _state} = WarpHandler.warp(state(), "prontera", 100, 120)

      refute_receive {:unit_lifecycle, %Event{}}
    end
  end

  describe "warp/4 remove-on-map-change statuses" do
    setup do
      stub_teardown()
      stub(Broadcast, :to_players, fn _visible, _packet, _opts -> :ok end)

      stub(UnitRegistry, :get_unit_info, fn _type, id ->
        {:ok, %{unit_id: id, race: :human, element: :neutral, boss_flag: false, stats: %{}}}
      end)

      :ok
    end

    defp arm_root_pair do
      link_id = make_ref()

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_bladestop,
          state: %{peer: {:mob, 9001}, link_id: link_id, root_level: 5}
        )

      :ok =
        StatusStorage.apply_status(:mob, 9001, :sc_bladestop,
          state: %{peer: {:player, 1000}, link_id: link_id, root_level: 5}
        )
    end

    test "a cross-map warp unroots both sides of a Root pair" do
      arm_root_pair()

      assert {:ok, _} = WarpHandler.warp(state(), "geffen", 100, 120)

      refute StatusStorage.has_status?(:player, 1000, :sc_bladestop)
      refute StatusStorage.has_status?(:mob, 9001, :sc_bladestop)
    end

    test "a same-map warp unroots both sides of a Root pair too" do
      arm_root_pair()

      assert {:ok, _} = WarpHandler.warp(state(), "prontera", 100, 120)

      refute StatusStorage.has_status?(:player, 1000, :sc_bladestop)
      refute StatusStorage.has_status?(:mob, 9001, :sc_bladestop)
    end
  end

  describe "leave_current_map/2" do
    test "vanishes observers, removes from the index and clears visibility" do
      expect(SpatialIndex, :get_visible_players, fn 1000 -> [2001, 2002] end)
      expect(SpatialIndex, :remove_player, fn 1000 -> :ok end)
      expect(SpatialIndex, :clear_visibility, fn 1000 -> :ok end)

      expect(Broadcast, :to_players, fn [2001, 2002], %UnitDespawn{gid: 1000, reason: 2}, opts ->
        assert opts[:exclude_id] == 1000
        :ok
      end)

      assert :ok =
               WarpHandler.leave_current_map(
                 state().game_state,
                 DespawnReason.logged_out()
               )
    end
  end
end
