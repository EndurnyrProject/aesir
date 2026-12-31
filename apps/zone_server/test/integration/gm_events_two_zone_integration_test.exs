defmodule Aesir.ZoneServer.Integration.GmEventsTwoZoneIntegrationTest do
  use Aesir.ZoneServer.TwoNodeCase
  require Aesir.TestWait
  alias Aesir.Commons.Models.Account
  alias Aesir.Factory
  alias Aesir.Net
  alias Aesir.Repo
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "an event crosses zones without sharing grants or map audiences", %{a: a, b: b} do
    host = staff(a, 4, 150)
    admin = staff(a, 99, 150)
    officer = staff(a, 10, 151)
    support = staff(a, 2, 152)
    guest = player(b, {"prt_in", 240, 139})
    await_player(a, guest)
    await_player(b, host)
    command(guest, "raisemap")
    packet(guest, %Net.ChatNotice{kind: :ERROR, text: "Insufficient permission"})
    command(host, "mapannounce blue  welcome")
    name = host.name
    packet(support, %Net.Announcement{source_name: ^name, text: "blue  welcome"})
    connection = guest.connection
    refute_receive {^connection, %Net.Announcement{text: "blue  welcome"}}
    command(host, "monster poring 1 Guest")
    packet(host, %Net.ChatNotice{text: "Spawned 1/1."})
    {:ok, other} = :erpc.call(b, Coordinator, :summon_mob, ["prt_in", 1002, 240, 139])
    command(host, "killmonster prt_in")
    packet(host, %Net.ChatNotice{text: "Insufficient permission"})
    command(host, "killmonster2")
    packet(host, %Net.ChatNotice{text: "prontera: killed: 1," <> _})
    assert {:ok, _} = :erpc.call(b, UnitRegistry, :get_unit, [:mob, other])
    command(admin, "killmonster prt_in")
    packet(admin, %Net.ChatNotice{text: "prt_in: killed: 1," <> _})

    Aesir.TestWait.assert_eventually(
      fn ->
        not match?({:ok, _}, :erpc.call(b, UnitRegistry, :get_unit, [:mob, other]))
      end,
      5000
    )

    PlayerSession.apply_damage(support.pid, 1_000_000, nil)
    assert state(support).action_state == :dead
    command(host, "raisemap")
    packet(support, %Net.ChatNotice{text: "Mercy has been shown."})
    packet(host, %Net.ChatNotice{text: "Raised: 1, unconfirmed: 0"})
    command(officer, "recall #{admin.id}")
    packet(officer, %Net.ChatNotice{text: "Recall failed: higher_rank."})
    command(support, "goto #{guest.name}")
    visitor = follow(support, b, "prt_in")
    packet(visitor, %Net.ChatNotice{text: "Jumped to " <> _})
    await_player(a, visitor)
    command(officer, "recall #{visitor.id}")
    returned = follow(visitor, a, "prontera")
    packet(officer, %Net.ChatNotice{text: "Recalled " <> _})
    assert state(returned).x == state(officer).x
    command(officer, "recallall")
    packet(officer, %Net.ChatNotice{text: "Insufficient permission"})
    command(admin, "recallall")
    winner = follow(guest, a, "prontera")

    packet(admin, %Net.ChatNotice{
      text: "Moved: 3, restricted: 0, skipped: 1, failed: 0, unconfirmed: 0"
    })

    loaded(officer)
    loaded(returned)
    command(admin, "item 501 1 #{winner.id}")
    packet(admin, %Net.ChatNotice{text: "Gave 1x " <> _})
    account = :erpc.call(a, Repo, :get!, [Account, host.auth.account_id])
    :erpc.call(a, Repo, :update!, [Ecto.Changeset.change(account, group_id: 0)])
    command(host, "monster poring")
    packet(host, %Net.ChatNotice{text: "Insufficient permission"})
  end

  test "the remote clear can commit after the reply expires without replay or local fallback", %{
    a: a,
    b: b
  } do
    host = staff(a, 4, 150)
    {:ok, local} = :erpc.call(a, Coordinator, :summon_mob, ["prontera", 1002, 150, 150])
    {:ok, remote} = :erpc.call(b, Coordinator, :summon_mob, ["prt_in", 1002, 240, 139])
    {:ok, {_, _, mob}} = :erpc.call(b, UnitRegistry, :get_unit, [:mob, remote])
    :ok = :sys.suspend(mob)

    try do
      command(host, "killmonster2 prt_in")
      packet(host, %Net.ChatNotice{kind: :ERROR, text: text})
      assert text =~ "prt_in: killed: 0"
      assert text =~ "unconfirmed: 1"
      {:messages, messages} = :erpc.call(b, Process, :info, [mob, :messages])

      assert [_] =
               for(
                 {:"$gen_call", from, {:combat, {:clear_on_map, "prt_in", _}}} <- messages,
                 do: from
               )
    after
      :ok = :sys.resume(mob)
    end

    Aesir.TestWait.assert_eventually(
      fn ->
        not match?({:ok, _}, :erpc.call(b, UnitRegistry, :get_unit, [:mob, remote]))
      end,
      5000
    )

    assert {:ok, {_, %{is_dead: false}, local_pid}} =
             :erpc.call(a, UnitRegistry, :get_unit, [:mob, local])

    assert :killed =
             Aesir.ZoneServer.Unit.Mob.MobSession.clear_on_map(
               local_pid,
               "prontera",
               :suppress_rewards
             )

    GenServer.stop(host.pid)
  end

  defp command(client, text), do: input(client, %Net.GmCommand{command: text})

  defp staff(peer, group, x),
    do: player(peer, {"prontera", x, 150}, account: Factory.build(:account, group_id: group))
end
