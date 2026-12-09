defmodule Aesir.ZoneServer.Mmo.Skill.PortalAccessTest do
  use ExUnit.Case, async: false

  import Mimic

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  setup :set_mimic_from_context

  test "reads a real player's typed stats without requiring map-local data for a remote destination" do
    player = %PlayerState{stats: %Stats{progression: %PlayerProgression{job_id: 4}}}
    stub(MapCache, :get, fn "izlude" -> {:error, :not_found} end)
    assert PortalAccess.allowed?(player, "izlude")
  end

  test "job entry uses a strict group-level bypass and intersects restricted zones" do
    restriction = %{"zone" => 4112, "group_level" => 100}
    flags = %{gvg_te: true}
    assert PortalAccess.job_allowed?(restriction, 101, flags, 0)
    refute PortalAccess.job_allowed?(restriction, 100, flags, 0)
    refute PortalAccess.job_allowed?(restriction, 0, %{}, 4096)
    assert PortalAccess.job_allowed?(restriction, 0, %{}, 32)
  end
end

defmodule Aesir.ZoneServer.Mmo.Skill.PortalAccessCombatBansTest do
  # Reloading the portal access index writes to shared state.
  use ExUnit.Case, async: false

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.DbTestSetup
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess

  @tag :tmp_dir
  test "returns only the combat bans enabled for a group", %{tmp_dir: root} do
    path = Path.join(root, Layout.rel_path("portal_access.yml", GameMode.mode()))
    File.mkdir_p!(Path.dirname(path))

    File.write!(path, """
    groups:
      '1': {disable_pvm: true, disable_pvp: false}
      '2': {disable_pvm: false, disable_pvp: true}
      '3': {disable_pvm: true, disable_pvp: true}
      '4': {disable_pvm: false, disable_pvp: false}
    """)

    :ok = DbTestSetup.stub_root(root)
    on_exit(&PortalAccess.reload/0)
    :ok = PortalAccess.reload()

    assert PortalAccess.combat_bans(1) == MapSet.new([:pvm])
    assert PortalAccess.combat_bans(2) == MapSet.new([:pvp])
    assert PortalAccess.combat_bans(3) == MapSet.new([:pvm, :pvp])
    assert PortalAccess.combat_bans(4) == MapSet.new()
    assert PortalAccess.combat_bans(5) == MapSet.new()
  end
end
