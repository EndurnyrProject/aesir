defmodule Aesir.ZoneServer.Gm.Commands.ItemTest do
  use Aesir.DataCase, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Commands.Item
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :setup_ets_tables

  defp ctx, do: %{game_state: %PlayerState{character_name: "GmChar"}, connection_pid: self()}

  defp register_target do
    pid = start_supervised!({Task, fn -> receive do: (:stop -> :ok) end})
    id = System.unique_integer([:positive])
    name = "ItemTarget#{id}x"
    player = %PlayerState{character_id: id, account_id: id, character_name: name}
    :ok = DirectoryHelpers.register_player(player, pid)
    {pid, id, name}
  end

  test "name" do
    assert Item.name() == "item"
  end

  describe "arg validation" do
    test "missing args" do
      assert {:error, "Usage: @item <item_id> <amount> [target]"} = Item.execute([], ctx())
    end

    test "non-integer id" do
      assert {:error, "Usage: @item <item_id> <amount> [target]"} =
               Item.execute(["abc", "10"], ctx())
    end

    test "non-positive amount" do
      assert {:error, "Usage: @item <item_id> <amount> [target]"} =
               Item.execute(["501", "0"], ctx())
    end
  end

  test "unknown item id" do
    assert {:error, "Item not found"} = Item.execute(["99999999", "10"], ctx())
  end

  test "no 3rd arg casts to self and reports the self name" do
    {:ok, item_def} = ItemManagement.get_item_by_id(501)

    assert {:ok, msg} = Item.execute(["501", "5"], ctx())
    assert msg == "Gave 5x #{item_def.name} to GmChar"
    assert_receive {:"$gen_cast", {:inventory, {:give_item, ^item_def, 5}}}
  end

  test "integer 3rd arg resolves the target via the registry" do
    {:ok, item_def} = ItemManagement.get_item_by_id(501)
    {target, id, name} = register_target()

    assert {:ok, msg} = Item.execute(["501", "3", "#{id}"], ctx())
    assert msg == "Gave 3x #{item_def.name} to #{name}"

    assert {:messages, [{:"$gen_cast", {:inventory, {:give_item, ^item_def, 3}}}]} =
             Process.info(target, :messages)
  end

  test "non-integer 3rd arg resolves the target by case-insensitive name" do
    {:ok, item_def} = ItemManagement.get_item_by_id(501)
    {target, _id, name} = register_target()

    assert {:ok, msg} = Item.execute(["501", "2", String.downcase(name)], ctx())
    assert msg == "Gave 2x #{item_def.name} to #{name}"

    assert {:messages, [{:"$gen_cast", {:inventory, {:give_item, ^item_def, 2}}}]} =
             Process.info(target, :messages)
  end

  test "offline integer target returns an error and casts nothing" do
    assert {:error, "Player not online"} = Item.execute(["501", "1", "4000"], ctx())
    refute_received {:"$gen_cast", {:inventory, {:give_item, _, _}}}
  end

  test "unknown name target returns an error and casts nothing" do
    assert {:error, "Player not online"} = Item.execute(["501", "1", "Nobody"], ctx())
    refute_received {:"$gen_cast", {:inventory, {:give_item, _, _}}}
  end
end
