defmodule Aesir.ZoneServer.Gm.DispatcherTest do
  use Aesir.DataCase, async: true
  use Mimic

  alias Aesir.Commons.Auth
  alias Aesir.Commons.Models.Account
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Gm.Dispatcher
  alias Aesir.ZoneServer.Mmo.Woe.Server
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :verify_on_exit!
  setup :set_mimic_from_context

  defmodule StubCommand do
    @behaviour Aesir.ZoneServer.Gm.Command

    @impl true
    def name, do: "stub"

    @impl true
    def required_level, do: 60

    @impl true
    def execute(args, _ctx), do: {:ok, "ran #{Enum.join(args, ",")}"}
  end

  defmodule FailingStubCommand do
    @behaviour Aesir.ZoneServer.Gm.Command

    @impl true
    def name, do: "fail"

    @impl true
    def required_level, do: 0

    @impl true
    def execute(_args, _ctx), do: {:error, "boom"}
  end

  defmodule ExplodingCommand do
    @behaviour Aesir.ZoneServer.Gm.Command

    @impl true
    def name, do: "boom"

    @impl true
    def required_level, do: 60

    @impl true
    def execute(_args, _ctx), do: raise("execute should not be called")
  end

  defp seed_account(gm_level) do
    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        username: "gm#{System.unique_integer([:positive])}",
        userid: "gm#{System.unique_integer([:positive])}",
        user_pass: "password",
        email: "gm@test.com",
        gm_level: gm_level
      })
      |> Repo.insert()

    account
  end

  defp ctx_for(account) do
    %{
      game_state: %PlayerState{account_id: account.id, character_id: 1000},
      connection_pid: self()
    }
  end

  defp receive_notice(timeout \\ 1000) do
    receive do
      {:send, :world, {:chat_notice, %ChatNotice{} = notice}} -> notice
    after
      timeout -> flunk("Expected a ChatNotice within #{timeout}ms")
    end
  end

  test "replies 'Unknown command' for an unregistered token" do
    ctx = ctx_for(seed_account(99))

    Dispatcher.dispatch("nope 1 2", ctx, %{})

    assert %ChatNotice{kind: :ERROR, text: "Unknown command"} = receive_notice()
  end

  test "a blocked GM gets a failure with the command as typed without an account lookup" do
    ctx = put_in(ctx_for(seed_account(99)).game_state.action_blocks, 0x080)
    reject(&Auth.get_account!/1)

    Dispatcher.dispatch("Warp prontera", ctx)
    assert %ChatNotice{kind: :ERROR, text: "@Warp failed."} = receive_notice()

    Dispatcher.dispatch("@Warp prontera 100 100", ctx)
    assert %ChatNotice{kind: :ERROR, text: "@@Warp failed."} = receive_notice()
    refute_received {:"$gen_cast", {:movement, {:warp, _, _, _}}}
  end

  test "blocked unknown commands get the block reply, but an empty line is still unknown" do
    ctx = put_in(ctx_for(seed_account(99)).game_state.action_blocks, 0x080)

    Dispatcher.dispatch("  NoSuchCommand\targ", ctx)
    assert %ChatNotice{kind: :ERROR, text: "@NoSuchCommand failed."} = receive_notice()

    Dispatcher.dispatch("  ", ctx)
    assert %ChatNotice{kind: :ERROR, text: "Unknown command"} = receive_notice()
  end

  test "denies a caller below required_level and does not call execute" do
    ctx = ctx_for(seed_account(10))

    Dispatcher.dispatch("boom", ctx, %{"boom" => ExplodingCommand})

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end

  test "runs the command and replies with its {:ok, msg} when gm_level is sufficient" do
    ctx = ctx_for(seed_account(60))

    Dispatcher.dispatch("stub 501 10", ctx, %{"stub" => StubCommand})

    assert %ChatNotice{kind: :INFO, text: "ran 501,10"} = receive_notice()
  end

  test "replies with the command's {:error, msg}" do
    ctx = ctx_for(seed_account(0))

    Dispatcher.dispatch("fail", ctx, %{"fail" => FailingStubCommand})

    assert %ChatNotice{kind: :ERROR, text: "boom"} = receive_notice()
  end

  test "routes @zeny to the calling GM's session" do
    ctx = ctx_for(seed_account(60))
    ctx = put_in(ctx.game_state.character_name, "GmChar")

    Dispatcher.dispatch("zeny 500", ctx)

    assert %ChatNotice{kind: :INFO, text: "Gave 500 Zeny to GmChar"} = receive_notice()
    assert_receive {:"$gen_cast", {:npc, {:credit_zeny, 500}}}
  end

  test "denies @zeny below GM level 60" do
    ctx = ctx_for(seed_account(59))

    Dispatcher.dispatch("zeny 500", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
    refute_received {:"$gen_cast", {:npc, {:credit_zeny, _}}}
  end

  test "routes @giveallskills to the calling GM's session" do
    ctx = ctx_for(seed_account(60))
    Phoenix.PubSub.subscribe(Aesir.PubSub, "player:1000")

    Dispatcher.dispatch("giveallskills", ctx)

    assert %ChatNotice{kind: :INFO, text: "Skills maximized"} = receive_notice()
    assert_receive {:progression, {:give_all_skills}}
  end

  test "denies @giveallskills below GM level 60" do
    ctx = ctx_for(seed_account(59))
    Phoenix.PubSub.subscribe(Aesir.PubSub, "player:1000")

    Dispatcher.dispatch("giveallskills", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
    refute_receive {:progression, {:give_all_skills}}
  end

  test "routes @agitstart to AgitStart, which starts WoE and replies" do
    ctx = ctx_for(seed_account(99))
    expect(Server, :start, fn -> :ok end)

    Dispatcher.dispatch("agitstart", ctx)

    assert %ChatNotice{kind: :INFO, text: "WoE started."} = receive_notice()
  end

  test "routes @agitend to AgitEnd, which stops WoE and replies" do
    ctx = ctx_for(seed_account(99))
    expect(Server, :stop, fn -> :ok end)

    Dispatcher.dispatch("agitend", ctx)

    assert %ChatNotice{kind: :INFO, text: "WoE ended."} = receive_notice()
  end

  test "denies @agitstart below GM level 99 without invoking Woe.Server" do
    ctx = ctx_for(seed_account(10))
    reject(&Server.start/0)

    Dispatcher.dispatch("agitstart", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end

  test "routes @PVPON case-insensitively to PvpOn; a bogus arg yields the usage reply" do
    ctx = ctx_for(seed_account(99))

    Dispatcher.dispatch("@PVPON bogus", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Usage: @pvpon [noparty] [noguild]"} =
             receive_notice()
  end

  test "denies @pvpon below GM level 99 without invoking PvpOn" do
    ctx = ctx_for(seed_account(10))

    Dispatcher.dispatch("pvpon noparty", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end

  test "denies @pvpoff below GM level 99 without invoking PvpOff" do
    ctx = ctx_for(seed_account(10))

    Dispatcher.dispatch("pvpoff", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end
end
