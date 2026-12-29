defmodule Aesir.ZoneServer.Gm.AccountGroupTaskTest do
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import ExUnit.CaptureIO

  alias Aesir.Commons.Auth
  alias Mix.Tasks.Aesir.Account.Group

  setup :set_mimic_from_context

  test "assigns and revokes membership without changing other privileges" do
    account = insert(:account, group_id: 0, gm_level: 60, state: 5)
    assign = fn id -> capture_io(fn -> assert :ok = Group.run([account.userid, id]) end) end
    output = assign.("4")
    assert output =~ "Account #{account.id}: group 0 -> 4"
    refute output =~ account.user_pass
    assert %{group_id: 4, gm_level: 60, state: 5} = Repo.reload!(account)
    assert assign.("4") =~ "unchanged"
    assert assign.("0") =~ "group 4 -> 0"
    assert Repo.reload!(account).group_id == 0
  end

  test "a rejected write never reports success" do
    account = insert(:account, group_id: 0)
    stub(Auth, :assign_group, fn _, _ -> {:error, Ecto.Changeset.change(account)} end)

    output =
      capture_io(fn -> assert_raise Mix.Error, fn -> Group.run([account.userid, "4"]) end end)

    refute output =~ "->"
  end

  test "invalid assignments leave membership unchanged" do
    account = insert(:account, group_id: 10)
    user = account.userid

    for args <- [
          [],
          [user],
          [user, "4", "extra"],
          ["missing_#{user}", "4"],
          [user, "8888"],
          [user, "-1"],
          [user, "+4"],
          [user, "4x"]
        ] do
      assert_raise Mix.Error, fn -> Group.run(args) end
    end

    assert Repo.reload!(account).group_id == 10
  end
end
