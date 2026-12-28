defmodule Aesir.ZoneServer.Mmo.Woe.ServerTest do
  use ExUnit.Case, async: false
  use Mimic

  @moduletag :capture_log

  import Aesir.TestWait

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Announcement
  alias Aesir.ZoneServer.Announcement.Flags
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Guild.Manager
  alias Aesir.ZoneServer.Guild.State
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleMobs
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Economy
  alias Aesir.ZoneServer.Mmo.Woe.Guardians
  alias Aesir.ZoneServer.Mmo.Woe.Persistence
  alias Aesir.ZoneServer.Mmo.Woe.Server
  alias Aesir.ZoneServer.Mmo.Woe.Services
  alias Aesir.ZoneServer.Mmo.Woe.Treasure
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @approval_skill_id 10_000
  @emperium_mob_id 1288

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = CastleStore.init()
    :ok = MapFlags.reload()

    server = start_supervised!(Server)

    stub(CastleMobs, :wipe, fn _castle -> :ok end)
    stub(CastleMobs, :seed, fn _castle -> :ok end)
    stub(CastleMobs, :clear, fn _castle -> :ok end)

    previous_release_ms = Application.get_env(:zone_server, :woe_castle_release_ms)
    Application.put_env(:zone_server, :woe_castle_release_ms, 0)

    on_exit(fn ->
      if is_nil(previous_release_ms),
        do: Application.delete_env(:zone_server, :woe_castle_release_ms),
        else: Application.put_env(:zone_server, :woe_castle_release_ms, previous_release_ms)
    end)

    {:ok, server: server}
  end

  defp castle_count, do: length(CastleDb.all())

  defp woe_color do
    {:ok, flag} = Flags.value("bc_woe")
    Flags.decode(flag, 0).color
  end

  describe "start/0" do
    test "arms every castle without an NPC owner event and broadcasts the WoE begun message" do
      test_pid = self()

      expect(Coordinator, :summon_mob, castle_count(), fn map, mob_id, x, y, opts ->
        send(test_pid, {:summon, map, mob_id, x, y, opts})
        {:ok, System.unique_integer([:positive])}
      end)

      reject(&Guardians.spawn_all/1)

      expect(Announcement, :to_all, 1, fn opts ->
        send(test_pid, {:announcement, opts})
        :ok
      end)

      assert :ok = Server.start()
      assert Server.active?()

      for castle <- CastleDb.all() do
        assert MapFlags.get(castle.map, :gvg)
        assert CastleStore.get(castle.id).siege_active?

        expected_opts =
          Economy.emperium_summon_opts(CastleStore.economy(castle.id).defense, GameMode.mode())

        assert_receive {:summon, map, @emperium_mob_id, x, y, ^expected_opts}, 200
        assert map == castle.map
        assert {x, y} == castle.emperium
        refute is_nil(CastleStore.get(castle.id).emperium_unit_id)
      end

      assert_receive {:announcement, opts}, 200
      assert opts.text == "WoE has begun"
      assert opts.color == woe_color()
      assert opts.style == :TOP
    end

    test "is idempotent" do
      expect(Coordinator, :summon_mob, castle_count(), fn _, _, _, _, _opts -> {:ok, 1} end)
      expect(Announcement, :to_all, 1, fn _opts -> :ok end)

      assert :ok = Server.start()
      assert :ok = Server.start()
      assert Server.active?()
    end

    test "arms a castle whose Emperium summon fails, without an Emperium" do
      [failed_castle | rest] = CastleDb.all()
      ok_castle = hd(rest)

      expect(Coordinator, :summon_mob, castle_count(), fn map, _, _, _, _opts ->
        if map == failed_castle.map do
          {:error, :map_not_found}
        else
          {:ok, System.unique_integer([:positive])}
        end
      end)

      expect(Announcement, :to_all, 1, fn _opts -> :ok end)

      assert :ok = Server.start()
      assert Server.active?()

      assert MapFlags.get(failed_castle.map, :gvg)
      assert CastleStore.get(failed_castle.id).siege_active?
      assert is_nil(CastleStore.get(failed_castle.id).emperium_unit_id)

      assert MapFlags.get(ok_castle.map, :gvg)
      assert CastleStore.get(ok_castle.id).siege_active?
      refute is_nil(CastleStore.get(ok_castle.id).emperium_unit_id)
    end

    test "clears every castle, sparing guardians and the Emperium, before raising its Emperium" do
      test_pid = self()
      reject(&CastleMobs.wipe/1)

      expect(CastleMobs, :clear, castle_count(), fn castle ->
        send(test_pid, {:clear, castle.id})
        :ok
      end)

      expect(Coordinator, :summon_mob, castle_count(), fn map, _, _, _, _opts ->
        castle = Enum.find(CastleDb.all(), &(&1.map == map))
        send(test_pid, {:summon, castle.id})
        {:ok, System.unique_integer([:positive])}
      end)

      expect(Announcement, :to_all, 1, fn _opts -> :ok end)

      assert :ok = Server.start()

      for castle <- CastleDb.all() do
        assert_receive {:clear, castle_id}, 200
        assert castle_id == castle.id
        assert_receive {:summon, ^castle_id}, 200
      end
    end

    test "keeps an Emperium that still lives instead of raising another" do
      [kept_castle | _] = CastleDb.all()
      :ok = UnitRegistry.register_unit(:mob, 77_001, Map, %{}, self())
      :ok = CastleStore.set_emperium(kept_castle.id, 77_001)
      kept_map = kept_castle.map

      expect(Coordinator, :summon_mob, castle_count() - 1, fn map, _, _, _, _opts ->
        refute map == kept_map
        {:ok, System.unique_integer([:positive])}
      end)

      stub(Announcement, :to_all, fn _opts -> :ok end)

      assert :ok = Server.start()
      assert CastleStore.get(kept_castle.id).emperium_unit_id == 77_001
    end
  end

  describe "stop/0" do
    test "clears gvg, kills only owned castles' Emperiums, and broadcasts the end and roll-call" do
      test_pid = self()
      [owned_castle | unowned_castles] = CastleDb.all()

      :ok =
        CastleStore.hydrate(%{
          owned_castle.id => %{
            guild_id: 9,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          }
        })

      stub(Coordinator, :summon_mob, fn map, mob_id, x, y, opts ->
        unit_id = System.unique_integer([:positive])
        :ok = UnitRegistry.register_unit(:mob, unit_id, Map, %{}, self())
        send(test_pid, {:summon, map, mob_id, x, y, opts})
        {:ok, unit_id}
      end)

      stub(Announcement, :to_all, fn opts -> send(test_pid, {:announcement, opts.text}) end)
      stub(Manager, :get, fn 9 -> {:error, :not_found} end)

      assert :ok = Server.start()
      for _ <- 1..castle_count(), do: assert_receive({:summon, _, _, _, _, _}, 200)
      assert_receive {:announcement, "WoE has begun"}, 200

      owned_map = owned_castle.map

      expect(MobSupervisor, :terminate_mob, 1, fn ^owned_map, pid ->
        assert pid == self()
        send(test_pid, {:despawn, owned_map})
        :ok
      end)

      reject(&Guardians.despawn_all/1)

      assert :ok = Server.stop()
      refute Server.active?()

      for castle <- CastleDb.all() do
        refute MapFlags.get(castle.map, :gvg)
        refute CastleStore.get(castle.id).siege_active?
      end

      assert_receive {:despawn, ^owned_map}, 200
      assert is_nil(CastleStore.get(owned_castle.id).emperium_unit_id)

      for castle <- unowned_castles do
        refute is_nil(CastleStore.get(castle.id).emperium_unit_id)
      end

      assert_receive {:announcement, "WoE has ended"}, 200

      owned_text = "#{owned_castle.name}: Guild #9"
      assert_receive {:announcement, ^owned_text}, 200

      for castle <- unowned_castles do
        text = "#{castle.name}: unoccupied"
        assert_receive {:announcement, ^text}, 200
      end
    end

    test "is idempotent" do
      stub(Coordinator, :summon_mob, fn _, _, _, _, _opts -> {:ok, 1} end)
      stub(Announcement, :to_all, fn _opts -> :ok end)

      assert :ok = Server.start()
      expect(Announcement, :to_all, 1 + castle_count(), fn _opts -> :ok end)

      assert :ok = Server.stop()
      assert :ok = Server.stop()
      refute Server.active?()
    end

    test "leaves the mob pack and the guardians as they are" do
      stub(Coordinator, :summon_mob, fn _, _, _, _, _opts -> {:ok, 1} end)
      stub(Announcement, :to_all, fn _opts -> :ok end)

      assert :ok = Server.start()

      reject(&CastleMobs.seed/1)
      reject(&CastleMobs.wipe/1)
      reject(&Guardians.despawn_all/1)

      assert :ok = Server.stop()
    end
  end

  describe "guild disband lifecycle event" do
    test "releases exactly the castles the disbanded guild owned, in order, and seeds them", %{
      server: server
    } do
      [castle_a1, castle_a2, castle_b | _] = CastleDb.all()
      stub(Coordinator, :summon_mob, fn _, _, _, _, _opts -> {:ok, 1} end)

      :ok =
        CastleStore.hydrate(%{
          castle_a1.id => %{
            guild_id: 5,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          },
          castle_a2.id => %{
            guild_id: 5,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          },
          castle_b.id => %{
            guild_id: 7,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          }
        })

      test_pid = self()

      expect(Guardians, :despawn_all, 2, fn castle ->
        send(test_pid, {:guardians_despawn, castle.id})
        :ok
      end)

      expect(Services, :on_release, 2, fn castle ->
        send(test_pid, {:services_release, castle.id})
        :ok
      end)

      expect(Persistence, :persist_release, 2, fn castle_id ->
        send(test_pid, {:persist_release, castle_id})
        :ok
      end)

      expect(Announcement, :to_all, 2, fn opts ->
        send(test_pid, {:announcement, opts.text})
        :ok
      end)

      expect(CastleMobs, :seed, 2, fn castle ->
        send(test_pid, {:seed, castle.id})
        :ok
      end)

      send(server, {:guild_lifecycle, {:disbanded, 5}})

      for castle <- [castle_a1, castle_a2] do
        assert_receive {:guardians_despawn, castle_id}, 200
        assert castle_id == castle.id
        assert_receive {:services_release, ^castle_id}, 200
        assert_receive {:persist_release, ^castle_id}, 200
        assert_receive {:announcement, text}, 200
        assert text == "Guild Base [#{castle.name}] has been abandoned"
        assert_receive {:seed, ^castle_id}, 200
      end

      refute Server.active?()
      assert is_nil(CastleStore.owner(castle_a1.id))
      assert is_nil(CastleStore.owner(castle_a2.id))
      assert CastleStore.owner(castle_b.id) == 7
    end

    test "repopulates a released castle even while the agit is active", %{server: server} do
      castle = hd(CastleDb.all())

      :ok =
        CastleStore.hydrate(%{
          castle.id => %{
            guild_id: 5,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          }
        })

      stub(Coordinator, :summon_mob, fn _, _, _, _, _opts -> {:ok, 1} end)
      stub(Announcement, :to_all, fn _opts -> :ok end)
      stub(Guardians, :despawn_all, fn _castle -> :ok end)
      stub(Services, :on_release, fn _castle -> :ok end)
      stub(Persistence, :persist_release, fn _castle_id -> :ok end)
      stub(Manager, :get, fn 5 -> {:error, :not_found} end)

      assert :ok = Server.start()
      test_pid = self()

      expect(CastleMobs, :seed, 1, fn released ->
        send(test_pid, {:seed, released.id})
        :ok
      end)

      send(server, {:guild_lifecycle, {:disbanded, 5}})
      castle_id = castle.id
      assert_receive {:seed, ^castle_id}, 200
      assert Server.active?()
    end

    test "a guild owning no castle triggers nothing", %{server: server} do
      reject(&Guardians.despawn_all/1)
      reject(&Services.on_release/1)
      reject(&Persistence.persist_release/1)
      reject(&Announcement.to_all/1)
      reject(&CastleMobs.seed/1)

      send(server, {:guild_lifecycle, {:disbanded, 999}})
      refute Server.active?()
    end
  end

  describe "maps-initialized lifecycle event" do
    test "seeds unowned castles with an Emperium and raises owned castles' guardians", %{
      server: server
    } do
      test_pid = self()
      [owned_castle | unowned_castles] = CastleDb.all()

      :ok =
        CastleStore.hydrate(%{
          owned_castle.id => %{
            guild_id: 9,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          }
        })

      expect(CastleMobs, :seed, length(unowned_castles), fn castle ->
        send(test_pid, {:seed, castle.id})
        :ok
      end)

      expect(Coordinator, :summon_mob, length(unowned_castles), fn map,
                                                                   @emperium_mob_id,
                                                                   _,
                                                                   _,
                                                                   _ ->
        send(test_pid, {:emperium, map})
        {:ok, System.unique_integer([:positive])}
      end)

      expect(Guardians, :spawn_all, 1, fn castle ->
        send(test_pid, {:guardians_spawn, castle.id})
        :ok
      end)

      refute Server.active?()
      send(server, {:map_lifecycle, :initialized})

      owned_id = owned_castle.id
      assert_receive {:guardians_spawn, ^owned_id}, 200

      for castle <- unowned_castles do
        castle_id = castle.id
        map = castle.map
        assert_receive {:seed, ^castle_id}, 200
        assert_receive {:emperium, ^map}, 200
      end

      refute_received {:seed, ^owned_id}
    end

    test "receives one castle when its map starts after boot", %{server: server} do
      test_pid = self()
      [castle, other | _rest] = CastleDb.all()

      stub(CastleMobs, :seed, fn seeded ->
        send(test_pid, {:seed, seeded.id})
        :ok
      end)

      stub(Coordinator, :summon_mob, fn map, @emperium_mob_id, _, _, _ ->
        send(test_pid, {:emperium, map})
        {:ok, System.unique_integer([:positive])}
      end)

      send(server, {:map_lifecycle, {:started, castle.map}})
      send(server, {:map_lifecycle, {:started, "prontera"}})
      send(server, {:map_lifecycle, {:stopped, other.map}})

      castle_id = castle.id
      map = castle.map
      assert_receive {:seed, ^castle_id}, 200
      assert_receive {:emperium, ^map}, 200
      refute_receive {:seed, _other}, 100
      assert Process.alive?(server)
    end

    test "does nothing when the agit is active", %{server: server} do
      stub(Coordinator, :summon_mob, fn _, _, _, _, _opts -> {:ok, 1} end)
      stub(Announcement, :to_all, fn _opts -> :ok end)

      assert :ok = Server.start()
      reject(&CastleMobs.seed/1)

      send(server, {:map_lifecycle, :initialized})
      assert Server.active?()
    end
  end

  describe "defense-scaled Emperium summon" do
    test "arms a defense-100 castle with the scaled stat bonus" do
      castle = hd(CastleDb.all())

      :ok =
        CastleStore.hydrate(%{
          castle.id => %{
            guild_id: nil,
            economy: 0,
            defense: 100,
            invested_economy: 0,
            invested_defense: 0
          }
        })

      test_pid = self()

      stub(Coordinator, :summon_mob, fn map, mob_id, x, y, opts ->
        send(test_pid, {:summon, map, mob_id, x, y, opts})
        {:ok, System.unique_integer([:positive])}
      end)

      stub(Announcement, :to_all, fn _opts -> :ok end)

      assert :ok = Server.start()

      opts =
        Enum.find_value(1..castle_count(), fn _ ->
          assert_receive {:summon, map, @emperium_mob_id, _x, _y, opts}, 200
          if map == castle.map, do: opts
        end)

      assert Keyword.fetch!(opts, :stat_bonus) == %{def: 34, mdef: 34}
      assert is_integer(Keyword.fetch!(opts, :hp_override))
    end
  end

  describe "conquest applies the economy penalty" do
    test "captured castle's economy and defense drop by 5 and daily counters clear" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        {:ok, System.unique_integer([:positive])}
      end)

      stub(Announcement, :to_all, fn _opts -> :ok end)

      stub(Manager, :get, fn guild_id ->
        {:ok,
         %State{
           guild_id: guild_id,
           name: "TestGuild",
           master_char_id: 501,
           learned_skills: %{@approval_skill_id => 1}
         }}
      end)

      stub(Persistence, :persist, fn _castle_id, _guild_id -> :ok end)
      stub(Persistence, :persist_economy, fn _castle_id, _state -> :ok end)

      castle = hd(CastleDb.all())

      :ok =
        CastleStore.hydrate(%{
          castle.id => %{
            guild_id: 9,
            economy: 20,
            defense: 20,
            invested_economy: 1,
            invested_defense: 2
          }
        })

      assert :ok = Server.start()
      live_unit_id = CastleStore.get(castle.id).emperium_unit_id

      expect(Guardians, :on_conquest, 1, fn conquered_castle ->
        assert conquered_castle.id == castle.id

        assert CastleStore.economy(castle.id) == %{
                 economy: 15,
                 defense: 15,
                 invested_economy: 0,
                 invested_defense: 0
               }

        :ok
      end)

      expect(Services, :on_conquest, 1, fn conquered_castle ->
        assert conquered_castle.id == castle.id
        :ok
      end)

      assert :ok =
               Lifecycle.publish_death(:mob, live_unit_id, castle.map, %{
                 attacker: {:player, 501},
                 character_id: 501,
                 guild_id: 7
               })

      assert_eventually(fn -> CastleStore.owner(castle.id) == 7 end)

      assert CastleStore.economy(castle.id) == %{
               economy: 15,
               defense: 15,
               invested_economy: 0,
               invested_defense: 0
             }
    end
  end

  describe "conquest activity" do
    test "names the castle, the guild that took it and the guild that held it before" do
      test_pid = self()

      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        {:ok, System.unique_integer([:positive])}
      end)

      stub(Announcement, :to_all, fn _opts -> :ok end)
      stub(Guardians, :on_conquest, fn _castle -> :ok end)
      stub(Services, :on_conquest, fn _castle -> :ok end)
      stub(Persistence, :persist, fn _castle_id, _guild_id -> :ok end)
      stub(Persistence, :persist_economy, fn _castle_id, _state -> :ok end)

      stub(Manager, :get, fn guild_id ->
        {:ok,
         %State{
           guild_id: guild_id,
           name: "TestGuild",
           master_char_id: 501,
           learned_skills: %{@approval_skill_id => 1}
         }}
      end)

      expect(Persistence, :persist_conquest_activity, fn castle_name, guild_id, previous_owner ->
        send(test_pid, {:conquest_activity, castle_name, guild_id, previous_owner})
        :ok
      end)

      castle = hd(CastleDb.all())

      :ok =
        CastleStore.hydrate(%{
          castle.id => %{
            guild_id: 9,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          }
        })

      assert :ok = Server.start()
      live_unit_id = CastleStore.get(castle.id).emperium_unit_id

      assert :ok =
               Lifecycle.publish_death(:mob, live_unit_id, castle.map, %{
                 attacker: {:player, 501},
                 character_id: 501,
                 guild_id: 7
               })

      castle_name = castle.name
      assert_receive {:conquest_activity, ^castle_name, 7, 9}
    end
  end

  describe "retained ownership skips guardian transfer" do
    test "an Emperium break without eligible guild credit keeps the owner and respawns at once" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        {:ok, System.unique_integer([:positive])}
      end)

      stub(Announcement, :to_all, fn _opts -> :ok end)
      reject(&Guardians.on_conquest/1)

      castle = hd(CastleDb.all())
      assert :ok = Server.start()
      reject(&CastleMobs.clear/1)
      live_unit_id = CastleStore.get(castle.id).emperium_unit_id

      assert :ok =
               Lifecycle.publish_death(:mob, live_unit_id, castle.map, %{
                 attacker: {:player, 501},
                 character_id: 501
               })

      assert_eventually(fn ->
        CastleStore.get(castle.id).emperium_unit_id not in [nil, live_unit_id]
      end)

      assert is_nil(CastleStore.owner(castle.id))
    end
  end

  describe "guardian death releases its slot" do
    test "clears the guardian slot and never attempts an Emperium claim" do
      test_pid = self()

      reject(&CastleStore.claim_break/3)

      castle = hd(CastleDb.all())
      guardian_unit_id = System.unique_integer([:positive])

      expect(Guardians, :release, fn unit_id ->
        assert unit_id == guardian_unit_id
        {:ok, {castle.id, 3}}
      end)

      expect(Guardians, :clear_slot, fn castle_id, slot ->
        send(test_pid, {:clear_slot, castle_id, slot})
        :ok
      end)

      assert :ok =
               Lifecycle.publish_death(:mob, guardian_unit_id, castle.map, %{
                 attacker: {:player, 501},
                 character_id: 501,
                 guild_id: 7
               })

      assert_receive {:clear_slot, castle_id, slot}, 200
      assert castle_id == castle.id
      assert slot == 3

      assert is_nil(CastleStore.owner(castle.id))
    end
  end

  describe "treasure release on lifecycle events" do
    test "termination on a castle map releases a live treasure slot" do
      castle = hd(CastleDb.all())
      :ets.insert(EtsTable.table_for(:castle_treasure), {{castle.id, 3}, 9_001})

      assert :ok = Lifecycle.publish_departure(:mob, 9_001, castle.map, :termination)

      assert_eventually(fn -> Treasure.live_slots(castle.id) == [] end)
    end

    test "death releases a live treasure slot and still reaches the Emperium path" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        {:ok, System.unique_integer([:positive])}
      end)

      stub(Announcement, :to_all, fn _opts -> :ok end)

      stub(Manager, :get, fn guild_id ->
        {:ok,
         %State{
           guild_id: guild_id,
           name: "TestGuild",
           master_char_id: 501,
           learned_skills: %{@approval_skill_id => 1}
         }}
      end)

      stub(Persistence, :persist, fn _castle_id, _guild_id -> :ok end)
      stub(Persistence, :persist_economy, fn _castle_id, _state -> :ok end)
      stub(Guardians, :on_conquest, fn _castle -> :ok end)
      stub(Services, :on_conquest, fn _castle -> :ok end)

      castle = hd(CastleDb.all())
      assert :ok = Server.start()
      live_unit_id = CastleStore.get(castle.id).emperium_unit_id

      :ets.insert(EtsTable.table_for(:castle_treasure), {{castle.id, 5}, live_unit_id})

      assert :ok =
               Lifecycle.publish_death(:mob, live_unit_id, castle.map, %{
                 attacker: {:player, 501},
                 character_id: 501,
                 guild_id: 7
               })

      assert_eventually(fn -> CastleStore.owner(castle.id) == 7 end)
      assert Treasure.live_slots(castle.id) == []
    end
  end
end
