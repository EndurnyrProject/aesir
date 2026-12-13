defmodule Aesir.ZoneServer.Script.DslPcBlockTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import ExUnit.CaptureLog

  alias Aesir.Commons.Auth
  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.QuestPersistence
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  defmodule TestNpc do
    @spec npc_id() :: :pc_block_test
    def npc_id, do: :pc_block_test
  end

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(Auth, :get_account!, fn _ -> %Account{group_id: 0} end)
    stub(Persistence, :load_inventory, fn _ -> [] end)
    stub(StatusPersistence, :restore_on_spawn, fn state -> state end)
    stub(StatusPersistence, :save_statuses, fn _ -> :ok end)
    stub(SkillCooldownPersistence, :restore_on_spawn, fn state -> state end)
    stub(SkillCooldownPersistence, :save_cooldowns, fn _ -> :ok end)
    stub(QuestPersistence, :load_on_spawn, fn state -> state end)
    :ok
  end

  test "sets and reads the attached player's action blocks" do
    ctx = attached_player()

    updated = Dsl.setpcblock(ctx, 0x58D, 1)

    assert ActionBlocks.mask(updated.game_state) == 0x58D
    assert ActionBlocks.mask(PlayerSession.get_state(ctx.session_pid).game_state) == 0x58D
    assert Dsl.getpcblock(updated) == 0x58D
  end

  test "reads the attached player's current blocks, not the script's snapshot" do
    ctx = attached_player()

    {:ok, _changed} = PlayerSession.script_apply(ctx.session_pid, {:set_pc_block, 0x58D, true})

    assert ActionBlocks.mask(ctx.game_state) == 0
    assert Dsl.getpcblock(ctx) == 0x58D
  end

  test "a positive state sets immunity and a nonpositive state clears it" do
    ctx = attached_player()

    immune = Dsl.setpcblock(ctx, 0x020, 1, ctx.account_id)
    assert Dsl.getpcblock(immune, ctx.account_id) == 0x020
    assert :immune in UnitRegistry.combat_flags(ctx.char_id)

    cleared = Dsl.setpcblock(immune, 0x020, -1)
    assert Dsl.getpcblock(cleared) == 0
    refute :immune in UnitRegistry.combat_flags(ctx.char_id)

    enabled = Dsl.setpcblock(cleared, 0x020, 2)
    assert Dsl.getpcblock(enabled) == 0x020
    assert Dsl.getpcblock(Dsl.setpcblock(enabled, 0x020, 0)) == 0
  end

  test "targets another online account without changing the caller's player" do
    caller = attached_player()
    target = attached_player()

    updated = Dsl.setpcblock(caller, 0x58D, 1, target.account_id)

    assert updated.game_state == caller.game_state
    assert Dsl.getpcblock(updated, target.account_id) == 0x58D
    assert ActionBlocks.mask(PlayerSession.get_state(target.session_pid).game_state) == 0x58D
    assert ActionBlocks.mask(PlayerSession.get_state(caller.session_pid).game_state) == 0
  end

  test "a detached script can set and read the blocks of an explicit online account" do
    ctx = Ctx.detached(TestNpc, 0)
    target = attached_player()

    updated = Dsl.setpcblock(ctx, 0x58D, 1, target.account_id)

    assert updated == ctx
    assert Dsl.getpcblock(updated, target.account_id) == 0x58D
  end

  test "logs an offline target without ending the script" do
    ctx = attached_player()

    assert capture_log([level: :error], fn ->
             assert %Ctx{status: :ok} = unchanged = Dsl.setpcblock(ctx, 0x58D, 1, 999_999)
             assert unchanged == ctx
           end) =~ ~r/setpcblock.*999999/

    assert capture_log([level: :error], fn ->
             assert Dsl.getpcblock(ctx, 999_999) == 0
           end) =~ ~r/getpcblock.*999999/
  end

  test "logs a target that disappears before the write without ending the script" do
    caller = attached_player()
    target = attached_player()
    stop_supervised!(target.char_id)
    UnitRegistry.register_player(target.game_state, target.session_pid)

    assert capture_log([level: :error], fn ->
             assert Dsl.setpcblock(caller, 0x58D, 1, target.account_id) == caller
           end) =~ "setpcblock: player with account id #{target.account_id} is not online"
  end

  test "ends the script when no player or account is supplied" do
    ctx = Ctx.detached(TestNpc, 0)

    assert {:script_end, %Ctx{status: {:error, :no_player}}} =
             catch_throw(Dsl.setpcblock(ctx, 0x58D, 1))

    assert {:script_end, %Ctx{status: {:error, :no_player}}} = catch_throw(Dsl.getpcblock(ctx))
  end

  defp attached_player do
    id = System.unique_integer([:positive])

    character = %Character{
      id: id,
      account_id: id + 1_000_000,
      name: "BlockedPlayer",
      class: 1,
      sex: "M",
      last_map: "prontera"
    }

    pid =
      start_supervised!({PlayerSession, %{character: character, connection_pid: self()}}, id: id)

    build(:script_ctx, game_state: PlayerSession.get_state(pid).game_state, session_pid: pid)
  end
end
