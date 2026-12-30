defmodule Aesir.ZoneServer.Gm.Commands.ZenyTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Commands.Zeny
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :setup_ets_tables

  defp ctx, do: %{game_state: %PlayerState{character_name: "GmChar"}, connection_pid: self()}

  test "grants zeny to the GM when only an amount is given" do
    assert {:ok, "Gave 500 Zeny to GmChar"} = Zeny.execute(["500"], ctx())
    assert_receive {:"$gen_cast", {:npc, {:credit_zeny, 500}}}
  end

  test "grants zeny to a named online character" do
    target = start_supervised!({Task, fn -> receive do: (:stop -> :ok) end})

    id = System.unique_integer([:positive])
    player = %PlayerState{character_id: id, account_id: id, character_name: "Zeny Char#{id}x"}
    :ok = DirectoryHelpers.register_player(player, target)

    assert {:ok, message} = Zeny.execute(["500", "zeny", "char#{id}x"], ctx())
    assert message == "Gave 500 Zeny to Zeny Char#{id}x"

    assert {:messages, [{:"$gen_cast", {:npc, {:credit_zeny, 500}}}]} =
             Process.info(target, :messages)
  end

  test "a name cut short finds its only player, and nobody when it fits several" do
    [first, second] =
      for suffix <- ["ar", "AS"] do
        target = start_supervised!({Task, fn -> receive do: (:stop -> :ok) end}, id: suffix)
        id = System.unique_integer([:positive])
        player = %PlayerState{character_id: id, account_id: id, character_name: "Nyxe#{suffix}"}
        :ok = DirectoryHelpers.register_player(player, target)
        target
      end

    assert {:ok, "Gave 7 Zeny to NyxeAS"} = Zeny.execute(["7", "nyxeas"], ctx())
    assert {:error, "Player not online"} = Zeny.execute(["9", "nyxea"], ctx())
    assert {:messages, []} = Process.info(first, :messages)

    assert {:messages, [{:"$gen_cast", {:npc, {:credit_zeny, 7}}}]} =
             Process.info(second, :messages)
  end

  test "rejects missing, invalid and non-positive amounts" do
    for args <- [[], ["abc"], ["0"], ["-5"], ["12oops"]] do
      assert {:error, "Usage: @zeny <amount> [character name]"} = Zeny.execute(args, ctx())
    end

    refute_received {:"$gen_cast", _}
  end

  test "does not grant zeny to an offline character" do
    assert {:error, "Player not online"} = Zeny.execute(["500", "Nobody"], ctx())
    refute_received {:"$gen_cast", _}
  end
end
