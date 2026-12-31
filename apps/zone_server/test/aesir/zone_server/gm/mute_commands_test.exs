defmodule Aesir.ZoneServer.Gm.MuteCommandsTest do
  use Aesir.DataCase, async: false
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.ZoneServer.Gm.Commands.Mute
  alias Aesir.ZoneServer.Gm.Sanctions

  test "signed decimal field, not a calendar duration" do
    for token <- ["", "-", "12m", "1.5", "1e2", "000000000001", "2147483648", "-2147483649"] do
      assert {:error, _} = Mute.execute([token, "Player"], %{})
    end

    assert {:ok, -2_147_483_648} = Mute.amount("-2147483648")
    assert {:ok, 0} = Mute.amount("0")
    assert {:ok, 42} = Mute.amount("+42")
    assert ["-12", "Two  Words"] = Sanctions.split([], %{raw_args: "-12 Two  Words"})
  end

  test "current group protects both penalties and reversals" do
    staff = insert(:account, group_id: 99)
    peer = insert(:account, group_id: 99)
    admin = insert(:account, group_id: 10)

    for action <- [:unmute, {:mute, 1}] do
      assert :ok = Sanctions.authorize(staff.id, peer.id, action)
      assert {:error, :higher_rank} = Sanctions.authorize(admin.id, peer.id, action)
      assert {:error, :unknown_rank} = Sanctions.authorize(staff.id, -1, action)
    end
  end
end
