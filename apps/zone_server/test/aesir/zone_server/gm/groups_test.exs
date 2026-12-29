defmodule Aesir.ZoneServer.Gm.GroupsTest do
  use ExUnit.Case, async: false

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.DbTestSetup
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess

  @moduletag :tmp_dir
  setup %{tmp_dir: root} do
    path = Path.join(root, Layout.rel_path("portal_access.yml", GameMode.mode()))
    File.mkdir_p!(Path.dirname(path))

    File.write!(path, """
    groups:
      '1': {name: Staff, level: 99, log_commands: true, all_commands: false, commands: [warp], char_commands: [item]}
      '2': {name: Operator, level: 0, log_commands: false, all_commands: true, commands: [], char_commands: []}
      '3': {name: Partial, level: 0, log_commands: false, all_commands: true, commands: [item]}
      '4': {name: Broken, level: 1, log_commands: false, all_commands: 'false', commands: [], char_commands: []}
      '5': {disable_pvm: true}
      '6': {name: Invalid, level: 0, log_commands: false, all_commands: true, commands: [42], char_commands: []}
    """)

    :ok = DbTestSetup.stub_root(root)
    on_exit(&PortalAccess.reload/0)
    PortalAccess.reload()
  end

  test "only grants in the requested scope or all-command access authorize a command" do
    assert {:ok, staff} = Groups.fetch(1)
    assert Groups.allowed?(staff, "warp", :command)
    refute Groups.allowed?(staff, "warp", :char_command)
    assert Groups.allowed?(staff, "item", :char_command)
    refute Groups.allowed?(staff, "item", :command)

    assert {:ok, operator} = Groups.fetch(2)

    for scope <- [:command, :char_command] do
      refute Groups.allowed?(staff, "zeny", scope)
      assert Groups.allowed?(operator, "zeny", scope)
    end
  end

  test "incomplete groups never grant access" do
    for id <- [3, 4, 5, 6, 7], do: assert(:error = Groups.fetch(id))
    assert PortalAccess.combat_bans(5) == MapSet.new([:pvm])
  end
end
