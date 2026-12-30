defmodule Aesir.ZoneServer.Gm.Commands.RepairAllTest do
  use Aesir.DataCase, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Commands.RepairAll
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :setup_ets_tables

  defp ctx, do: %{game_state: %PlayerState{character_name: "GmChar"}, connection_pid: self()}

  defp register_target do
    pid = start_supervised!({Task, fn -> receive do: (:stop -> :ok) end})
    id = System.unique_integer([:positive])
    name = "RepairTarget#{id}x"
    player = %PlayerState{character_id: id, account_id: id, character_name: name}
    :ok = DirectoryHelpers.register_player(player, pid)
    {pid, id, name}
  end

  test "name" do
    assert RepairAll.name() == "repairall"
  end

  test "no args casts to self and reports the self name" do
    assert {:ok, msg} = RepairAll.execute([], ctx())
    assert msg == "Repaired all broken items for GmChar"
    assert_receive {:"$gen_cast", {:inventory, :repair_all}}
  end

  test "integer arg resolves the target via the registry" do
    {target, id, name} = register_target()

    assert {:ok, msg} = RepairAll.execute(["#{id}"], ctx())
    assert msg == "Repaired all broken items for #{name}"

    assert {:messages, [{:"$gen_cast", {:inventory, :repair_all}}]} =
             Process.info(target, :messages)
  end

  test "name arg resolves the target by case-insensitive name" do
    {target, _id, name} = register_target()

    assert {:ok, msg} = RepairAll.execute([String.downcase(name)], ctx())
    assert msg == "Repaired all broken items for #{name}"

    assert {:messages, [{:"$gen_cast", {:inventory, :repair_all}}]} =
             Process.info(target, :messages)
  end

  test "offline integer target returns an error and casts nothing" do
    assert {:error, "Player not online"} = RepairAll.execute(["4000"], ctx())
    refute_received {:"$gen_cast", {:inventory, :repair_all}}
  end

  test "unknown name target returns an error and casts nothing" do
    assert {:error, "Player not online"} = RepairAll.execute(["Nobody"], ctx())
    refute_received {:"$gen_cast", {:inventory, :repair_all}}
  end
end
