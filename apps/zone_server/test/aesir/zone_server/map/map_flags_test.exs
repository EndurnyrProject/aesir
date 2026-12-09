defmodule Aesir.ZoneServer.Map.MapFlagsTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.DbTestSetup
  alias Aesir.ZoneServer.Map.CacheLoader
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.MapFlags.StaticFlags

  @cache_path Path.join(:code.priv_dir(:zone_server), "maps.mcache")

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = MapFlags.reload()
    :ok
  end

  describe "reload/0" do
    test "loads static flags for castle maps and leaves non-castle maps empty" do
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true
      assert MapFlags.get("aldeg_cas01", :nosave) == true
      assert MapFlags.get("aldeg_cas01", :noteleport) == true
      assert MapFlags.get("aldeg_cas01", :nowarp) == true
      assert MapFlags.get("aldeg_cas01", :noreturn) == true

      refute MapFlags.get("prontera", :gvg_castle)
      refute MapFlags.get("prontera", :nosave)
      refute MapFlags.get("prontera", :noteleport)
      refute MapFlags.get("prontera", :nowarp)
      refute MapFlags.get("prontera", :noreturn)
      refute MapFlags.get("prontera", :gvg)
      refute MapFlags.get("prontera", :pvp)
    end

    test "loads static PvP flags for the production PvP rooms alongside castle flags" do
      assert MapFlags.get("pvp_y_1-2", :pvp) == true
      assert MapFlags.get("pvp_y_8-2", :pvp) == true
      refute MapFlags.get("pvp_y_1-2", :gvg_castle)
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true
    end

    test "is idempotent" do
      assert :ok = MapFlags.reload()
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true
      assert MapFlags.get("prontera", :gvg_castle) == false
    end
  end

  describe "get/2" do
    test "returns false for an unknown flag" do
      refute MapFlags.get("aldeg_cas01", :nonexistent_flag)
      refute MapFlags.get("prontera", :nonexistent_flag)
    end

    test "returns false for a known flag on a map that does not have it" do
      refute MapFlags.get("aldeg_cas01", :gvg)
      refute MapFlags.get("aldeg_cas01", :pvp)
    end
  end

  describe "set_runtime/3 and clear_runtime/2" do
    test "set_runtime then get returns true; clear_runtime reverts to static" do
      refute MapFlags.get("aldeg_cas01", :gvg)

      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, true)
      assert MapFlags.get("aldeg_cas01", :gvg) == true

      :ok = MapFlags.clear_runtime("aldeg_cas01", :gvg)
      refute MapFlags.get("aldeg_cas01", :gvg)
    end

    test "overlay precedence: static true + overlay false -> get returns false" do
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true

      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg_castle, false)
      refute MapFlags.get("aldeg_cas01", :gvg_castle)

      :ok = MapFlags.clear_runtime("aldeg_cas01", :gvg_castle)
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true
    end

    test "unknown flags are ignored: set_runtime/clear_runtime are no-ops" do
      assert :ok = MapFlags.set_runtime("aldeg_cas01", :flying, true)
      refute MapFlags.get("aldeg_cas01", :flying)
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true

      assert :ok = MapFlags.clear_runtime("aldeg_cas01", :flying)
      refute MapFlags.get("aldeg_cas01", :flying)
    end

    test "pvp_noparty/pvp_noguild roundtrip through set_runtime/get/clear_runtime to static false" do
      for flag <- [:pvp_noparty, :pvp_noguild] do
        refute MapFlags.get("prontera", flag)

        :ok = MapFlags.set_runtime("prontera", flag, true)
        assert MapFlags.get("prontera", flag) == true

        :ok = MapFlags.clear_runtime("prontera", flag)
        refute MapFlags.get("prontera", flag)
      end
    end
  end

  describe "nochat" do
    test "is off by default and settable at runtime" do
      refute MapFlags.get("prontera", :nochat)

      :ok = MapFlags.set_runtime("prontera", :nochat, true)
      assert MapFlags.get("prontera", :nochat) == true
    end
  end

  describe "flags/1" do
    test "returns merged view of static flags and true runtime overlays" do
      flags = MapFlags.flags("aldeg_cas01")

      assert flags[:gvg_castle] == true
      assert flags[:nosave] == true
      assert flags[:noteleport] == true
      assert flags[:nowarp] == true
      assert flags[:noreturn] == true
      refute Map.has_key?(flags, :gvg)
    end

    test "true runtime entries appear in the merged view" do
      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, true)
      flags = MapFlags.flags("aldeg_cas01")
      assert flags[:gvg] == true
    end

    test "agrees with get/2 when an overlay shadows a static flag" do
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true

      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg_castle, false)

      refute MapFlags.get("aldeg_cas01", :gvg_castle)
      assert MapFlags.flags("aldeg_cas01")[:gvg_castle] == false
    end

    test "non-castle map has no flags" do
      flags = MapFlags.flags("prontera")
      refute Map.has_key?(flags, :gvg_castle)
      refute Map.has_key?(flags, :nosave)
      refute Map.has_key?(flags, :noteleport)
      refute Map.has_key?(flags, :nowarp)
      refute Map.has_key?(flags, :noreturn)
      refute Map.has_key?(flags, :gvg)
    end
  end

  describe "StaticFlags.load/1" do
    @tag :tmp_dir
    test "parses a valid map-flags file into a static index", %{tmp_dir: dir} do
      path = Path.join(dir, "map_flags.yml")

      File.write!(path, """
      - map: pvp_y_1-2
        flags: [pvp]
      - map: arena
        flags: [pvp, pvp_noparty, pvp_noguild]
      """)

      assert StaticFlags.load(path) == %{
               "pvp_y_1-2" => %{pvp: true},
               "arena" => %{pvp: true, pvp_noparty: true, pvp_noguild: true}
             }
    end

    @tag :tmp_dir
    test "merges repeated rows for the same map into one flag set", %{tmp_dir: dir} do
      path = Path.join(dir, "map_flags.yml")

      File.write!(path, """
      - map: pvp_y_1-2
        flags: [pvp]
      - map: pvp_y_1-2
        flags: [pvp_noparty]
      """)

      assert StaticFlags.load(path) == %{
               "pvp_y_1-2" => %{pvp: true, pvp_noparty: true}
             }
    end

    @tag :tmp_dir
    test "raises ArgumentError on an unknown flag", %{tmp_dir: dir} do
      path = Path.join(dir, "map_flags.yml")

      File.write!(path, """
      - map: pvp_y_1-2
        flags: [pvpp]
      """)

      assert_raise ArgumentError, fn -> StaticFlags.load(path) end
    end

    @tag :tmp_dir
    test "raises ArgumentError on a row that is not a map", %{tmp_dir: dir} do
      path = Path.join(dir, "map_flags.yml")

      File.write!(path, """
      - not_a_map_row
      """)

      assert_raise ArgumentError, fn -> StaticFlags.load(path) end
    end

    @tag :tmp_dir
    test "raises YamlElixir.ParsingError on malformed YAML", %{tmp_dir: dir} do
      path = Path.join(dir, "map_flags.yml")

      File.write!(path, """
      - map: pvp_y_1-2
        flags: *unmatched_alias
      """)

      assert_raise YamlElixir.ParsingError, fn -> StaticFlags.load(path) end
    end
  end

  describe "import overlay" do
    @tag :tmp_dir
    test "replaces one map's flags", %{tmp_dir: root} do
      on_exit(&MapFlags.reload/0)

      File.write!(Path.join(root, "map_flags.yml"), """
      - map: arena
        flags: [pvp]
      - map: untouched
        flags: [pvp_noparty]
      """)

      mode_dir = Path.join(root, Layout.mode_dir(GameMode.mode()))
      File.mkdir_p!(mode_dir)
      File.write!(Path.join(mode_dir, "portal_access.yml"), "maps: {}\njobs: {}\ngroups: {}\n")
      File.mkdir_p!(Path.join(mode_dir, "map_flags"))
      File.write!(Path.join([mode_dir, "map_flags", "scripts.yml"]), "[]\n")

      import = Path.join([root, "import", "map_flags.yml"])
      File.mkdir_p!(Path.dirname(import))

      File.write!(import, """
      - map: arena
        flags: [pvp_noparty]
      """)

      :ok = DbTestSetup.stub_root(root)
      assert :ok = MapFlags.reload()
      assert MapFlags.flags("arena") == %{pvp_noparty: true}
      assert MapFlags.flags("untouched") == %{pvp_noparty: true}
    end
  end

  describe "invincible_time/1" do
    @tag :tmp_dir
    test "reads the active mode's times, an import row overriding one map", %{tmp_dir: root} do
      on_exit(&MapFlags.reload/0)

      File.write!(Path.join(root, "map_flags.yml"), "[]\n")
      mode_dir = Path.join(root, Layout.mode_dir(GameMode.mode()))
      File.mkdir_p!(mode_dir)

      File.write!(Path.join(mode_dir, "portal_access.yml"), "maps: {}\njobs: {}\ngroups: {}\n")
      File.mkdir_p!(Path.join(mode_dir, "map_flags"))
      File.write!(Path.join([mode_dir, "map_flags", "scripts.yml"]), "[]\n")

      File.write!(Path.join(mode_dir, "map_invincible_time.yml"), """
      - map: castle
        time: 10000
      - map: other
        time: 5000
      """)

      import = Path.join([root, "import", "map_invincible_time.yml"])
      File.mkdir_p!(Path.dirname(import))
      File.write!(import, "- map: other\n  time: 0\n")

      :ok = DbTestSetup.stub_root(root)
      :ok = MapFlags.reload()

      assert MapFlags.invincible_time("castle") == 10_000
      assert MapFlags.invincible_time("other") == 0
      assert MapFlags.invincible_time("prontera") == nil
    end
  end

  describe "same-map static merge" do
    test "castle flags and a loader-supplied pvp flag coexist on one map" do
      on_exit(&MapFlags.reload/0)
      stub(StaticFlags, :load, fn -> %{"aldeg_cas01" => %{pvp: true}} end)
      :ok = MapFlags.reload()

      assert MapFlags.get("aldeg_cas01", :pvp) == true
      assert MapFlags.get("aldeg_cas01", :gvg_castle) == true
    end
  end

  describe "production static file maps exist in maps.mcache" do
    test "every map named by StaticFlags.load/0 exists in the production cache" do
      {:ok, cache_maps} = CacheLoader.load_cache(@cache_path)

      for map_name <- Map.keys(StaticFlags.load()) do
        assert Map.has_key?(cache_maps, map_name), "missing map #{map_name}"
      end
    end
  end

  describe "versus?/1 and gvg?/1" do
    test "includes dungeon, TE and battleground flags independently of agit" do
      for agit <- [false, true], flag <- [:gvg_dungeon, :gvg_te, :battleground] do
        :ok = MapFlags.set_agit(agit)
        :ok = MapFlags.set_runtime("versus_test", flag, true)
        assert MapFlags.versus?("versus_test")
        :ok = MapFlags.clear_runtime("versus_test", flag)
      end

      :ok = MapFlags.set_runtime("versus_test", :gvg_te_castle, true)

      for agit <- [false, true] do
        :ok = MapFlags.set_agit(agit)
        refute MapFlags.versus?("versus_test")
      end

      :ok = MapFlags.set_agit(false)
    end

    test "a castle counts only while the agit runs" do
      refute MapFlags.versus?("aldeg_cas01")
      refute MapFlags.gvg?("aldeg_cas01")

      :ok = MapFlags.set_agit(true)

      assert MapFlags.versus?("aldeg_cas01")
      assert MapFlags.gvg?("aldeg_cas01")
      refute MapFlags.versus?("prontera")

      :ok = MapFlags.set_agit(false)

      refute MapFlags.versus?("aldeg_cas01")
    end

    test "a gvg_te map is gvg whatever the agit, a TE castle alone is not" do
      :ok = MapFlags.set_runtime("versus_test", :gvg_te, true)

      for agit <- [false, true] do
        :ok = MapFlags.set_agit(agit)
        assert MapFlags.gvg?("versus_test")
      end

      :ok = MapFlags.clear_runtime("versus_test", :gvg_te)
      :ok = MapFlags.set_runtime("versus_test", :gvg_te_castle, true)

      for agit <- [false, true] do
        :ok = MapFlags.set_agit(agit)
        refute MapFlags.gvg?("versus_test")
      end

      :ok = MapFlags.set_agit(false)
    end

    test "a pvp map is versus but not gvg, a gvg map is both" do
      assert MapFlags.versus?("pvp_y_1-2")
      refute MapFlags.gvg?("pvp_y_1-2")

      :ok = MapFlags.set_runtime("prontera", :gvg, true)

      assert MapFlags.versus?("prontera")
      assert MapFlags.gvg?("prontera")
    end
  end
end
