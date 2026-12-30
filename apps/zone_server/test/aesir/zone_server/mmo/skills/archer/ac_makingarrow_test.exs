defmodule Aesir.ZoneServer.Mmo.Skills.Archer.AcMakingarrowTest do
  @moduledoc """
  Drives the real Arrow Crafting dialog through the real interaction runtime:
  `on_talk/1` runs in a supervised `Script.Interaction`, dialog frames land in
  the test mailbox (the ctx's `connection_pid`), and the crafting ops route
  through a minimal session GenServer that records each `{:script_apply, op}`.
  Only real data is used (arrows.yml + the item catalog).
  """
  use ExUnit.Case, async: false

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.NpcDialog
  alias Aesir.Net.NpcInteract
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Archer.AcMakingarrow
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Interaction
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  # Branch of Dead Tree -> 40 Mute Arrows (arrows.yml, imported from rAthena).
  @source_id 604
  @product_id 1769
  @dialog_gid 0x6000_0000

  # Records every script op in the test mailbox and leaves the game state
  # untouched; the dialog only reads the inventory before its select.
  defmodule Session do
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init({game_state, test_pid}), do: {:ok, {game_state, test_pid}}

    @impl true
    def handle_call({:npc, {:script_apply, op}}, _from, {game_state, test_pid} = state) do
      send(test_pid, {:script_op, op})
      {:reply, {:ok, game_state}, state}
    end

    @impl true
    def handle_cast(_message, state), do: {:noreply, state}

    # Passes the script's frames on to the test, which is the connection.
    @impl true
    def handle_info(:connection_closed, state), do: {:stop, :normal, state}

    def handle_info({:send, _channel, _payload} = frame, {_game_state, test_pid} = state) do
      send(test_pid, frame)
      {:noreply, state}
    end
  end

  # Accepts the material's removal and refuses the arrows.
  defmodule FullSession do
    use GenServer

    def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

    @impl true
    def init({game_state, test_pid}), do: {:ok, {game_state, test_pid}}

    @impl true
    def handle_call({:npc, {:script_apply, {:give_item, _id, _qty} = op}}, _from, state) do
      send(elem(state, 1), {:script_op, op})
      {:reply, {:error, :inventory_full}, state}
    end

    def handle_call({:npc, {:script_apply, op}}, _from, {game_state, test_pid} = state) do
      send(test_pid, {:script_op, op})
      {:reply, {:ok, game_state}, state}
    end

    @impl true
    def handle_cast(_message, state), do: {:noreply, state}

    # Passes the script's frames on to the test, which is the connection.
    @impl true
    def handle_info({:send, _channel, _payload} = frame, {_game_state, test_pid} = state) do
      send(test_pid, frame)
      {:noreply, state}
    end
  end

  setup do
    game_state = %PlayerState{
      character_id: 9001,
      account_id: 9000,
      inventory: %{0 => %InventoryItem{nameid: @source_id, amount: 3}}
    }

    {:ok, session_pid} = Session.start_link({game_state, self()})
    %{game_state: game_state, session_pid: session_pid}
  end

  defp start_dialog(game_state, session_pid) do
    ctx =
      Ctx.from_session(
        %{game_state: game_state, connection_pid: self()},
        {:npc, AcMakingarrow}
      )

    {:ok, pid} = Interaction.start(session_pid, AcMakingarrow, %{ctx | npc_gid: @dialog_gid})
    ref = Process.monitor(pid)
    {pid, ref}
  end

  defp interact(pid, response) do
    send(pid, {:npc_interact, %NpcInteract{npc_id: @dialog_gid, response: response}})
  end

  describe "cast/4" do
    test "stages the crafting dialog on pending_interaction" do
      caster = %PlayerState{character_id: 9001, map_name: "prontera", x: 100, y: 100}
      {:ok, definition} = Catalog.by_name(:ac_makingarrow)

      assert {:ok, %PlayerState{pending_interaction: AcMakingarrow}} =
               AcMakingarrow.cast(caster, :self, 1, definition)
    end
  end

  describe "on_talk/1" do
    test "lists held materials, crafts the choice, and closes",
         %{game_state: game_state, session_pid: session_pid} do
      {pid, ref} = start_dialog(game_state, session_pid)

      {:ok, %{name: source_name}} = ItemManagement.get_item_by_id(@source_id)
      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :MENU, options: options}}}
      assert options == [source_name]

      interact(pid, {:choice, 1})

      assert_receive {:script_op, {:delitem, @source_id, 1}}
      assert_receive {:script_op, {:give_item, @product_id, 40}}
      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :CLOSE, text: text}}}
      assert text =~ "40x"
      interact(pid, {:close, true})
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end

    @tag :capture_log
    test "reports a failed craft when the arrows are refused",
         %{game_state: game_state} do
      {:ok, session_pid} = FullSession.start_link({game_state, self()})
      {pid, ref} = start_dialog(game_state, session_pid)

      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :MENU}}}
      interact(pid, {:choice, 1})

      assert_receive {:script_op, {:give_item, @product_id, 40}}
      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :CLOSE, text: text}}}
      assert text =~ "fail to craft"
      interact(pid, {:close, true})
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end

    test "closes with a notice when no material is held", %{session_pid: session_pid} do
      {pid, ref} = start_dialog(%PlayerState{character_id: 9001, account_id: 9000}, session_pid)

      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :CLOSE, text: text}}}
      assert text =~ "no materials"
      refute_received {:script_op, _}
      interact(pid, {:close, true})
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    end

    test "an out-of-range choice disconnects without crafting",
         %{game_state: game_state, session_pid: session_pid} do
      {pid, ref} = start_dialog(game_state, session_pid)

      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :MENU}}}
      session_ref = Process.monitor(session_pid)
      interact(pid, {:choice, 99})

      assert_receive {:DOWN, ^session_ref, :process, ^session_pid, :normal}
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      refute_received {:send, _, {:npc_dialog, %NpcDialog{expect: :CLOSE}}}
      refute_received {:script_op, _}
    end

    test "cancel ends the interaction without crafting",
         %{game_state: game_state, session_pid: session_pid} do
      {pid, ref} = start_dialog(game_state, session_pid)

      assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :MENU}}}
      interact(pid, {:cancel, true})

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      refute_received {:script_op, _}
    end
  end
end
