defmodule Aesir.ZoneServer.Gm.DispatcherTest do
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import ExUnit.CaptureLog

  alias Aesir.Commons.Auth
  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Account
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.DbTestSetup
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Dispatcher
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess
  alias Aesir.ZoneServer.Mmo.Woe.Server
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :verify_on_exit!
  setup :set_mimic_from_context

  defmodule StubCommand do
    @behaviour Aesir.ZoneServer.Gm.Command

    @impl true
    def name, do: "stub"

    @impl true
    def execute(args, _ctx), do: {:ok, "ran #{Enum.join(args, ",")}"}
  end

  defmodule FailingStubCommand do
    @behaviour Aesir.ZoneServer.Gm.Command

    @impl true
    def name, do: "fail"

    @impl true
    def execute(_args, _ctx), do: {:error, "boom"}
  end

  defmodule ExplodingCommand do
    @behaviour Aesir.ZoneServer.Gm.Command

    @impl true
    def name, do: "boom"

    @impl true
    def execute(_args, _ctx), do: raise("execute should not be called")
  end

  defp seed_account(group_id, gm_level \\ 0) do
    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        username: "gm#{System.unique_integer([:positive])}",
        userid: "gm#{System.unique_integer([:positive])}",
        user_pass: "password",
        email: "gm@test.com",
        group_id: group_id,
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
    reject(&Auth.get_account/1)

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

  test "denies a caller without the command grant and does not call execute" do
    ctx = ctx_for(seed_account(10))

    Dispatcher.dispatch("boom", ctx, %{"boom" => ExplodingCommand})

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end

  test "runs the command and replies with its {:ok, msg} when all commands are granted" do
    ctx = ctx_for(seed_account(99))

    Dispatcher.dispatch("stub 501 10", ctx, %{"stub" => StubCommand})

    assert %ChatNotice{kind: :INFO, text: "ran 501,10"} = receive_notice()
  end

  test "replies with the command's {:error, msg}" do
    ctx = ctx_for(seed_account(99))

    Dispatcher.dispatch("fail", ctx, %{"fail" => FailingStubCommand})

    assert %ChatNotice{kind: :ERROR, text: "boom"} = receive_notice()
  end

  @tag :tmp_dir
  test "named prizes never fall back to self", %{tmp_dir: root} = context do
    setup_ets_tables(context)
    path = Path.join(root, Layout.rel_path("portal_access.yml", GameMode.mode()))
    File.mkdir_p!(Path.dirname(path))

    File.write!(path, """
    groups:
      '7': {name: Self, level: 1, log_commands: false, all_commands: false, commands: [zeny, item, rentitem, itembound], char_commands: []}
      '8': {name: Named, level: 1, log_commands: true, all_commands: false, commands: [], char_commands: [zeny, item, rentitem, itembound]}
    """)

    :ok = DbTestSetup.stub_root(root)
    on_exit(&PortalAccess.reload/0)
    :ok = PortalAccess.reload()
    issuer = put_in(ctx_for(seed_account(7)).game_state.character_name, "Issuer")
    named = ctx_for(seed_account(8))

    for command <- ["zeny 5", "item 501 1", "rentitem 501 1", "itembound 501 1 char"] do
      for target <- ["Issuer", "Target Char"] do
        Dispatcher.dispatch("#{command} #{target}", issuer)
        assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
      end

      Dispatcher.dispatch(command, named)
      assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
      Dispatcher.dispatch("#{command} Offline", named)
      assert %ChatNotice{kind: :ERROR, text: "Player not online"} = receive_notice()
    end

    refute_received {:"$gen_cast", _}
    Dispatcher.dispatch("zeny", issuer)
    assert %ChatNotice{kind: :ERROR, text: "Usage: " <> _} = receive_notice()
  end

  test "logs only safe identifiers and outcomes for logging groups", context do
    Logger.put_module_level(Dispatcher, :info)
    on_exit(fn -> Logger.delete_module_level(Dispatcher) end)
    setup_ets_tables(context)
    target = start_supervised!({Task, fn -> receive do: (:stop -> :ok) end})

    id = System.unique_integer([:positive])
    name = "Logged Char#{id}x"
    player = %PlayerState{character_id: id, account_id: id, character_name: name}
    :ok = DirectoryHelpers.register_player(player, target)

    account = seed_account(4)
    ctx = ctx_for(account)
    log = capture_log(fn -> Dispatcher.dispatch("@ZeNy 333 #{name}", ctx) end)
    message = "Gave 333 Zeny to #{name}"
    assert %ChatNotice{kind: :INFO, text: ^message} = receive_notice()

    for value <- [
          "gm_command",
          "account_id: #{account.id}",
          "character_id: 1000",
          "group_id: 4",
          "target_id: #{id}",
          "command: \"zeny\"",
          "scope: :char_command",
          "outcome: :accepted"
        ],
        do: assert(log =~ value)

    for value <- ["Logged Char", "password", "333 Logged"], do: refute(log =~ value)
    denied = capture_log(fn -> Dispatcher.dispatch("@AgitStart secret_payload", ctx) end)
    assert denied =~ "outcome: :denied"
    refute denied =~ "secret_payload"
    admin = ctx_for(seed_account(99))
    broadcast = capture_log(fn -> Dispatcher.dispatch("broadcast self secret_payload", admin) end)
    assert broadcast =~ "outcome: :accepted"
    assert capture_log(fn -> Dispatcher.dispatch("warp", admin) end) =~ "outcome: :error"
    refute broadcast =~ "secret_payload"
    player = ctx_for(seed_account(0))
    refute capture_log(fn -> Dispatcher.dispatch("zeny 1", player) end) =~ "gm_command"
  end

  test "revocation takes effect on the next command" do
    account = seed_account(4, 99)
    ctx = ctx_for(account)
    Dispatcher.dispatch("@ZeNy 5", ctx)
    assert %ChatNotice{kind: :INFO} = receive_notice()
    assert_received {:"$gen_cast", {:npc, {:credit_zeny, 5}}}
    {:ok, _} = Auth.assign_group(account, 0)
    Dispatcher.dispatch("zeny 5", ctx)
    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
    refute_received {:"$gen_cast", _}
  end

  test "missing account and unknown group deny privately before execution" do
    account = seed_account(777, 99)

    for id <- [account.id, -1, nil] do
      ctx = put_in(ctx_for(account).game_state.account_id, id)
      Dispatcher.dispatch("boom", ctx, %{"boom" => ExplodingCommand})
      assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
    end
  end

  test "mapmove requires the canonical warp grant" do
    Dispatcher.dispatch("@MaPmOvE prontera 1 2", ctx_for(seed_account(10)))
    assert %ChatNotice{kind: :INFO} = receive_notice()
    assert_received {:"$gen_cast", {:movement, {:warp, "prontera", 1, 2}}}
    Dispatcher.dispatch("mapmove prontera 1 2", ctx_for(seed_account(0)))
    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
    refute_received {:"$gen_cast", _}
  end

  test "routes @zeny to the calling GM's session" do
    ctx = ctx_for(seed_account(4))
    ctx = put_in(ctx.game_state.character_name, "GmChar")

    Dispatcher.dispatch("zeny 500", ctx)

    assert %ChatNotice{kind: :INFO, text: "Gave 500 Zeny to GmChar"} = receive_notice()
    assert_receive {:"$gen_cast", {:npc, {:credit_zeny, 500}}}
  end

  test "denies @zeny for Law Enforcement" do
    ctx = ctx_for(seed_account(10))

    Dispatcher.dispatch("zeny 500", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
    refute_received {:"$gen_cast", {:npc, {:credit_zeny, _}}}
  end

  test "routes @giveallskills to the calling GM's session" do
    ctx = ctx_for(seed_account(99))
    DirectoryHelpers.receive_as(1000)

    Dispatcher.dispatch("giveallskills", ctx)

    assert %ChatNotice{kind: :INFO, text: "Skills maximized"} = receive_notice()
    assert_receive {:progression, {:give_all_skills}}
  end

  test "denies @giveallskills for Law Enforcement" do
    ctx = ctx_for(seed_account(10))
    DirectoryHelpers.receive_as(1000)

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

  test "denies @agitstart without a grant without invoking Woe.Server" do
    ctx = ctx_for(seed_account(10))
    reject(&Server.start/0)

    Dispatcher.dispatch("agitstart", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end

  test "routes @PVPON case-insensitively to PvpOn; a bogus arg yields the usage reply" do
    ctx = ctx_for(seed_account(4))

    Dispatcher.dispatch("@PVPON bogus", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Usage: @pvpon [noparty] [noguild]"} =
             receive_notice()
  end

  test "denies @pvpon without a grant without invoking PvpOn" do
    ctx = ctx_for(seed_account(10))

    Dispatcher.dispatch("pvpon noparty", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end

  test "denies @pvpoff without a grant without invoking PvpOff" do
    ctx = ctx_for(seed_account(10))

    Dispatcher.dispatch("pvpoff", ctx)

    assert %ChatNotice{kind: :ERROR, text: "Insufficient permission"} = receive_notice()
  end
end
