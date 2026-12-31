defmodule Aesir.ZoneServer.Gm.JailCommandsTest do
  use Aesir.DataCase, async: false
  alias Aesir.ZoneServer.Gm.Commands.JailFor
  alias Aesir.ZoneServer.Gm.Commands.JailTime
  alias Aesir.ZoneServer.Gm.Sanctions
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.SanctionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    %{ctx: %{game_state: %PlayerState{character_id: 815, account_id: 89}, connection_pid: self()}}
  end

  test "private sentence query ignores another character's name", %{ctx: ctx} do
    assert {:error, "You are not in jail."} = JailTime.execute(["Other"], ctx)
    StatusStorage.apply_status(:player, 815, :sc_jailed, val1: 2_147_483_647)
    assert {:ok, "You are jailed indefinitely."} = JailTime.execute([], ctx)
  end

  test "reject sub-minute changes and never truncate a name", %{ctx: ctx} do
    assert {:error, _} = JailFor.execute(["59s", "Target"], ctx)

    for name <- ["", String.duplicate("a", 24)] do
      assert {:error, _} = Sanctions.start(ctx, name, :jail)
    end
  end

  test "replacement login cannot receive a pending sanction", %{ctx: ctx} do
    state = %SessionState{
      game_state: ctx.game_state,
      connection_pid: self(),
      directory_entry: self()
    }

    target = %{char_id: 815, account_id: 89, pid: self(), login: nil, name: "Someone"}

    assert {:reply, {:error, :not_online}, ^state} =
             SanctionHandler.handle_command(target, 89, :jail, state)
  end
end
