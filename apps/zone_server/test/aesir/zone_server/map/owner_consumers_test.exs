defmodule Aesir.ZoneServer.Map.OwnerConsumersTest do
  # Replaces the node-wide NPC registry and adds a map to the shared map cache.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestWait, only: [assert_eventually: 1]
  import ExUnit.CaptureLog

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.SessionAuth
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.Announcement
  alias Aesir.ZoneServer.CharacterLoader
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleMobs
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Server, as: WoeServer
  alias Aesir.ZoneServer.Npc.ClockScheduler
  alias Aesir.ZoneServer.Npc.Events
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor

  # A map the placement table gives to another zone: it never runs here.
  @elsewhere "owner_consumers_elsewhere"

  defmodule Fixtures do
    @moduledoc false
    @spec handle(String.t(), String.t(), Aesir.ZoneServer.Script.Ctx.t()) ::
            Aesir.ZoneServer.Script.Ctx.t()
    def handle(name, label, ctx) do
      send(:owner_consumers_probe, {:ran, name, label})
      ctx
    end
  end

  defmodule LocalNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 61, y: 61, sprite: 58, name: "OwnerLocal"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnMinute59", ctx), do: Fixtures.handle("OwnerLocal", "OnMinute59", ctx)
    def on_event("OnGo", ctx), do: Fixtures.handle("OwnerLocal", "OnGo", ctx)
  end

  defmodule ElsewhereNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{map: "owner_consumers_elsewhere", x: 5, y: 5, sprite: 58, name: "OwnerElsewhere"}
      ]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnMinute59", ctx), do: Fixtures.handle("OwnerElsewhere", "OnMinute59", ctx)
    def on_event("OnGo", ctx), do: Fixtures.handle("OwnerElsewhere", "OnGo", ctx)
  end

  defmodule UnplacedNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "owner_consumers_unplaced", x: 5, y: 5, sprite: 58, name: "OwnerUnplaced"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnMinute59", ctx), do: Fixtures.handle("OwnerUnplaced", "OnMinute59", ctx)
    def on_event("OnGo", ctx), do: Fixtures.handle("OwnerUnplaced", "OnGo", ctx)
  end

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@elsewhere, MapData.new(@elsewhere, 20, 20)})
    Placement.reload(config: [zones: %{"elsewhere" => [@elsewhere]}])

    on_exit(fn ->
      :ets.delete(EtsTable.table_for(:map_cache), @elsewhere)
      Placement.reload(maps: [])
    end)

    :ok
  end

  describe "NPC events" do
    setup do
      {:ok, _} = Registry.register(Aesir.ZoneServer.MapRegistry, {:unit, "prontera"}, nil)
      Aesir.TestProbe.register!(:owner_consumers_probe)

      # A map made up after the placement table was built, as tests do.
      unplaced = "owner_consumers_unplaced"
      :ets.insert(EtsTable.table_for(:map_cache), {unplaced, MapData.new(unplaced, 20, 20)})
      on_exit(fn -> :ets.delete(EtsTable.table_for(:map_cache), unplaced) end)
      NpcRegistry.reload([LocalNpc, ElsewhereNpc, UnplacedNpc])

      on_exit(fn -> :persistent_term.erase(NpcRegistry) end)
    end

    test "a clock label does not fire for an NPC on a map that does not run on this node" do
      scheduler =
        start_supervised!({ClockScheduler, name: nil, now_fun: fn -> ~N[2026-07-05 23:59:00] end})

      send(scheduler, :tick)

      assert_receive {:ran, "OwnerLocal", "OnMinute59"}
      assert_receive {:ran, "OwnerUnplaced", "OnMinute59"}
      refute_receive {:ran, "OwnerElsewhere", _label}
    end

    test "a targeted event on a map that does not run on this node logs an error and runs nothing" do
      log = capture_log(fn -> assert :ok = Events.trigger("OwnerElsewhere::OnGo") end)

      assert log =~ "OwnerElsewhere"
      assert log =~ @elsewhere
      refute_receive {:ran, "OwnerElsewhere", _label}
    end

    test "a targeted event reaches an NPC on a map of this node" do
      assert :ok = Events.trigger("OwnerLocal::OnGo")

      assert_receive {:ran, "OwnerLocal", "OnGo"}
    end

    test "an NPC on a map the placement table does not know still receives events" do
      assert :ok = Events.trigger("OwnerUnplaced", "OnGo")
      assert :ok = Events.trigger_all("OnGo")

      assert_receive {:ran, "OwnerUnplaced", "OnGo"}
      assert_receive {:ran, "OwnerUnplaced", "OnGo"}
    end
  end

  describe "a login" do
    setup do
      stub(SessionManager, :validate_session, fn 100, 1234, 5678 -> {:ok, %{}} end)
      stub(SessionManager, :consume_zone_token, fn 100, 50, _token -> :ok end)
      reject(&SessionManager.set_user_online/4)
      reject(&PlayerSupervisor.start_player/1)

      {:ok, auth: %SessionAuth{account_id: 100, login_id1: 1234, login_id2: 5678, char_id: 50}}
    end

    @tag :capture_log
    test "to a map that does not run on this node is refused", %{auth: auth} do
      character = %Character{id: 50, account_id: 100, last_map: @elsewhere, last_x: 1, last_y: 1}
      stub(CharacterLoader, :load_character, fn 50, 100 -> {:ok, character} end)

      assert {:error, :map_unavailable} = ZoneServer.handle_message(auth, :control, %{})
    end

    @tag :capture_log
    test "that returns to a save point on a map that does not run on this node is refused",
         %{auth: auth} do
      character = %Character{
        id: 50,
        account_id: 100,
        last_map: "gld_dun01",
        last_x: 1,
        last_y: 1,
        save_map: @elsewhere
      }

      stub(CharacterLoader, :load_character, fn 50, 100 -> {:ok, character} end)

      assert {:error, :map_unavailable} = ZoneServer.handle_message(auth, :control, %{})
    end
  end

  describe "the siege" do
    setup do
      Aesir.TestEtsSetup.setup_ets_tables(%{})
      :ok = CastleStore.init()
      :ok = MapFlags.reload()

      # One castle of this node and one whose map runs elsewhere.
      [here, other | _rest] = CastleDb.all()
      {:ok, _} = Registry.register(Aesir.ZoneServer.MapRegistry, {:unit, here.map}, nil)
      elsewhere = %{other | map: @elsewhere}
      stub(CastleDb, :all, fn -> [here, elsewhere] end)
      stub(CastleMobs, :seed, fn _castle -> :ok end)
      stub(Announcement, :to_all, fn _opts -> :ok end)
      test = self()

      stub(Coordinator, :summon_mob, fn map, _mob_id, _x, _y, _opts ->
        send(test, {:emperium, map})
        {:ok, System.unique_integer([:positive])}
      end)

      server = start_supervised!(WoeServer)
      Mimic.allow(CastleDb, self(), server)
      Mimic.allow(CastleMobs, self(), server)
      Mimic.allow(Announcement, self(), server)
      Mimic.allow(Coordinator, self(), server)

      {:ok, here: here, elsewhere: elsewhere, server: server}
    end

    @tag :capture_log
    test "arms and disarms only the castles whose map runs on this node",
         %{here: here, elsewhere: elsewhere} do
      assert :ok = WoeServer.start()

      assert CastleStore.get(here.id).siege_active?
      assert MapFlags.get(here.map, :gvg)
      assert_receive {:emperium, map} when map == here.map
      refute CastleStore.get(elsewhere.id).siege_active?
      refute MapFlags.get(@elsewhere, :gvg)
      refute_receive {:emperium, @elsewhere}

      assert :ok = WoeServer.stop()

      refute CastleStore.get(here.id).siege_active?
    end

    @tag :capture_log
    test "a released castle whose map no longer runs on this node is not repopulated",
         %{here: here, elsewhere: elsewhere, server: server} do
      test = self()

      stub(CastleMobs, :seed, fn castle ->
        send(test, {:seeded, castle.id})
        :ok
      end)

      stub(CastleDb, :by_id, fn id ->
        if id == elsewhere.id, do: {:ok, elsewhere}, else: {:ok, here}
      end)

      send(server, {:castles_released, [elsewhere.id, here.id]})

      here_id = here.id
      assert_receive {:seeded, ^here_id}
      refute_receive {:seeded, _elsewhere}
    end

    @tag :capture_log
    test "is opened on a castle whose map starts while it runs",
         %{here: here, server: server} do
      assert :ok = WoeServer.start()
      assert_receive {:emperium, _map}
      CastleStore.set_siege(here.id, false)
      MapFlags.clear_runtime(here.map, :gvg)

      send(server, {:map_lifecycle, {:started, here.map}})

      assert_eventually(fn -> CastleStore.get(here.id).siege_active? end)
      assert MapFlags.get(here.map, :gvg)
    end
  end
end
