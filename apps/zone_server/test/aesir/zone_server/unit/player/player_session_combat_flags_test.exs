defmodule Aesir.ZoneServer.Unit.Player.PlayerSessionCombatFlagsTest do
  # Reloading the portal access index writes to shared state.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.DbTestSetup
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @tag :tmp_dir
  test "login registers the account group's combat bans and leaves group zero unflagged", %{
    tmp_dir: root
  } do
    path = Path.join(root, Layout.rel_path("portal_access.yml", GameMode.mode()))
    File.mkdir_p!(Path.dirname(path))

    File.write!(path, """
    groups:
      '0': {disable_pvm: false, disable_pvp: false}
      '37': {disable_pvm: true}
    """)

    on_exit(&PortalAccess.reload/0)

    Task.async(fn ->
      :ok = DbTestSetup.stub_root(root)
      PortalAccess.reload()
    end)
    |> Task.await()

    stub(StatusPersistence, :restore_on_spawn, fn state -> state end)

    banned = insert(:character, account: build(:account, group_id: 37))
    unrestricted = insert(:character, account: build(:account, group_id: 0))

    assert {:ok, banned_session} =
             PlayerSession.init(%{character: banned, connection_pid: self()})

    assert banned_session.game_state.combat_bans == MapSet.new([:pvm])
    assert UnitRegistry.combat_flags(banned.id) == MapSet.new([:pvm])

    assert {:ok, _session} =
             PlayerSession.init(%{character: unrestricted, connection_pid: self()})

    assert :ets.lookup(EtsTable.table_for(:unit_registry), {:combat_flags, unrestricted.id}) == []
  end
end
