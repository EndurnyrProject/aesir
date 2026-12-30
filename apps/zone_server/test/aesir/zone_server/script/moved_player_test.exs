defmodule Aesir.ZoneServer.Script.MovedPlayerTest do
  # Loads the NPC registry, which is global.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Player.Directory

  @item 501

  defmodule CurrentSession do
    @moduledoc "The session a player moved to: reports each request and grants it."
    use GenServer

    @impl GenServer
    def init({player, test}), do: {:ok, {player, test}}

    @impl GenServer
    def handle_call(request, _from, {player, test} = state) do
      send(test, {:applied, request})
      {:reply, {:ok, player}, state}
    end

    @impl GenServer
    def handle_cast(request, {_player, test} = state) do
      send(test, {:applied, request})
      {:noreply, state}
    end
  end

  defmodule LeftSession do
    @moduledoc """
    The session a player left, which the directory still names. It passes each
    request on once, a call with its original caller.
    """
    use GenServer

    @impl GenServer
    def init({player, current}) do
      {:ok, _entry} = Directory.register(player)
      {:ok, current}
    end

    @impl GenServer
    def handle_call(request, from, current) do
      send(current, {:"$gen_call", from, request})
      {:noreply, current}
    end

    @impl GenServer
    def handle_cast(request, current) do
      GenServer.cast(current, request)
      {:noreply, current}
    end
  end

  setup :set_mimic_from_context

  test "a grant, a warp and an attached timer reach a moved player's current session once" do
    id = 4_000_000 + System.unique_integer([:positive])
    account = id + 1_000_000_000
    player = build(:player_state, character_id: id, account_id: account)
    current = start_session(CurrentSession, {player, self()})
    start_session(LeftSession, {player, current})

    stub(Items, :by_id, fn @item ->
      {:ok, %ItemDefinition{id: @item, aegis_name: "P", name: "P", type: :healing}}
    end)

    ctx = build(:script_ctx, game_state: build(:player_state), session_pid: self())

    assert Dsl.getitem2(ctx, @item, 2, 1, 0, 0, 0, 0, 0, 0, account) == ctx
    assert_received {:applied, {:npc, {:script_apply, {:give_item2, @item, 2, _attrs}}}}

    assert Dsl.delitem(ctx, @item, 1, account) == ctx
    assert_received {:applied, {:npc, {:script_apply, {:delitem, @item, 1}}}}

    assert Dsl.warpchar(ctx, "izlude", 12, 13, id) == ctx
    assert_receive {:applied, {:movement, {:warp, "izlude", 12, 13}}}

    NpcRegistry.reload([])
    on_exit(fn -> :persistent_term.erase(NpcRegistry) end)
    gid = System.unique_integer([:positive])
    npc = start_supervised!({NpcSession, gid: gid})

    :ok = NpcSession.init_timer(gid, id)
    :ok = NpcSession.stop_timer(gid)
    assert_receive {:applied, {:npc, {:timer_start, ^gid, 0, ^npc}}}
    assert_receive {:applied, {:npc, :timer_stop}}

    refute_received {:applied, _request}
  end

  defp start_session(module, arg) do
    start_supervised!(%{id: module, start: {GenServer, :start_link, [module, arg]}})
  end
end
