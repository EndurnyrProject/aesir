defmodule Aesir.ZoneServer.Script.DslExtendedItemGrantsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.ItemDrop.FloorCell
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  @sword 1101
  @potion 501
  @egg 9001

  defmodule StubSession do
    use GenServer

    def start_link(test), do: GenServer.start_link(__MODULE__, test)

    @impl true
    def init(test), do: {:ok, test}

    @impl true
    def handle_call({:npc, {:script_apply, op}}, _from, test) do
      send(test, {:script_apply, self(), op})
      {:reply, {:ok, %PlayerState{character_id: 1}}, test}
    end
  end

  setup do
    defs = %{
      @sword => %ItemDefinition{id: @sword, aegis_name: "Sword", name: "Sword", type: :weapon},
      @potion => %ItemDefinition{id: @potion, aegis_name: "Red_Potion", name: "P", type: :healing},
      @egg => %ItemDefinition{id: @egg, aegis_name: "Egg", name: "Egg", type: :pet_egg}
    }

    stub(Items, :by_id, &Map.fetch(defs, &1))
    {:ok, session} = StubSession.start_link(self())
    %{session: session}
  end

  defp ctx(session) do
    %Ctx{
      char_id: 1,
      account_id: 100,
      connection_pid: self(),
      session_pid: session,
      game_state: %PlayerState{character_id: 1, map_name: "prontera"},
      source: {:npc, :test}
    }
  end

  defp max_refine, do: if(GameMode.mode() == :renewal, do: 20, else: 10)

  describe "getitem2" do
    test "gear keeps identify and attribute and caps the refine", %{session: s} do
      Dsl.getitem2(ctx(s), @sword, 1, 0, 99, 1, 4001, 0, 0, 0)

      assert_received {:script_apply, ^s, {:give_item2, @sword, 1, attrs}}
      assert %{identify: 0, refine: refine, attribute: 1, card0: 4001} = attrs
      assert refine == max_refine()
    end

    test "a pet egg is identified and unrefined but keeps its attribute", %{session: s} do
      Dsl.getitem2(ctx(s), @egg, 1, 0, 5, 1, 0, 0, 0, 0)

      assert_received {:script_apply, ^s,
                       {:give_item2, @egg, 1, %{identify: 1, refine: 0, attribute: 1}}}
    end

    test "any other item is identified, unrefined and without attribute", %{session: s} do
      Dsl.getitem2(ctx(s), @potion, 3, 0, 5, 1, 0, 0, 0, 0)

      assert_received {:script_apply, ^s,
                       {:give_item2, @potion, 3, %{identify: 1, refine: 0, attribute: 0}}}
    end

    test "grants to the online player of an account id, and does nothing for an offline one", %{
      session: s
    } do
      {:ok, target} = StubSession.start_link(self())

      stub(UnitRegistry, :get_char_id_by_account, fn
        200 -> {:ok, 2}
        _other -> {:error, :not_found}
      end)

      stub(UnitRegistry, :get_unit, fn :player, 2 ->
        {:ok, {PlayerState, %PlayerState{}, target}}
      end)

      assert %Ctx{status: :ok} = Dsl.getitem2(ctx(s), @sword, 1, 1, 0, 0, 0, 0, 0, 0, 200)
      assert_received {:script_apply, ^target, {:give_item2, @sword, 1, _attrs}}

      assert %Ctx{status: :ok} = Dsl.getitem2(ctx(s), @sword, 1, 1, 0, 0, 0, 0, 0, 0, 300)
      refute_received {:script_apply, _pid, _op}
    end

    @tag :capture_log
    test "an unknown item fails the command and the script goes on", %{session: s} do
      assert %Ctx{status: :ok, failures: [{:getitem, :unknown_item}]} =
               Dsl.getitem2(ctx(s), 1, 1, 1, 0, 0, 0, 0, 0, 0)

      refute_received {:script_apply, _pid, _op}
    end
  end

  test "a lost reply from another player's session is reported once and never repeated", %{
    session: s
  } do
    test = self()
    id = 1_000_000 + System.unique_integer([:positive])
    player = build(:player_state, character_id: id, account_id: id)
    :ok = UnitRegistry.register_player(player, s)
    on_exit(fn -> UnitRegistry.unregister_player(player.character_id) end)

    stub(PlayerSession, :script_apply, fn pid, op ->
      send(test, {:applied, op})
      exit({:timeout, {GenServer, :call, [pid, op, 5_000]}})
    end)

    assert %Ctx{status: :ok, failures: [{:give_item2, :unconfirmed}]} =
             Dsl.getitem2(ctx(s), @potion, 1, 1, 0, 0, 0, 0, 0, 0, player.account_id)

    assert_received {:applied, _give}
    refute_received {:applied, _give}

    assert {:script_end, %Ctx{status: {:error, :unconfirmed}}} =
             catch_throw(Dsl.delitem(ctx(s), @potion, 1, player.account_id))

    assert_received {:applied, _delete}
    refute_received {:applied, _delete}
  end

  describe "the option and bound variants" do
    test "getitem3 adds the random options", %{session: s} do
      options = [%{id: 3, value: 5, param: 0}]
      Dsl.getitem3(ctx(s), @sword, 1, 1, 0, 0, 0, 0, 0, 0, options)

      assert_received {:script_apply, ^s, {:give_item2, @sword, 1, %{random_options: ^options}}}
    end

    @tag :capture_log
    test "getitembound2/3 bind the item and refuse a binding outside 0..4", %{session: s} do
      Dsl.getitembound2(ctx(s), @sword, 1, 1, 0, 0, 0, 0, 0, 0, 4)
      assert_received {:script_apply, ^s, {:give_item2, @sword, 1, %{bound: 4}}}

      Dsl.getitembound3(ctx(s), @sword, 1, 1, 0, 0, 0, 0, 0, 0, 2, [%{id: 3, value: 1, param: 0}])

      assert_received {:script_apply, ^s,
                       {:give_item2, @sword, 1, %{bound: 2, random_options: [_]}}}

      assert %Ctx{status: :ok, failures: [{:getitembound, :bad_bound}]} =
               Dsl.getitembound2(ctx(s), @sword, 1, 1, 0, 0, 0, 0, 0, 0, 5)

      refute_received {:script_apply, _pid, _op}
    end
  end

  describe "makeitem2/3" do
    setup do
      stub(MapCache, :get, fn
        "prontera" -> {:ok, %{xs: 400, ys: 400}}
        _other -> {:error, :not_found}
      end)

      stub(FloorCell, :around, fn _map, x, y -> {x + 1, y} end)

      stub(Coordinator, :drop_items, fn map, items, x, y ->
        send(self(), {:floor, map, items, x, y})
        :ok
      end)

      :ok
    end

    test "puts the item with the type's attributes next to the cell", %{session: s} do
      Dsl.makeitem2(ctx(s), @sword, 1, "prontera", 100, 120, 0, 99, 2, 4001, 0, 0, 0)

      refine = max_refine()

      assert_received {:floor, "prontera",
                       [
                         {@sword, 1, 101, 120, false,
                          %{refine: ^refine, attribute: 2, cards: [4001, 0, 0, 0]}}
                       ], 101, 120}

      Dsl.makeitem3(ctx(s), @potion, 3, "this", 10, 10, 0, 5, 2, 0, 0, 0, 0, [
        %{id: 3, value: 1, param: 0}
      ])

      assert_received {:floor, "prontera",
                       [
                         {@potion, 3, 11, 10, true,
                          %{random_options: [%{id: 3, value: 1, param: 0}]}}
                       ], 11, 10}
    end

    @tag :capture_log
    test "an unknown map does nothing, an unknown item fails the command, a detached `this` ends the script",
         %{session: s} do
      assert %Ctx{status: :ok} =
               Dsl.makeitem2(ctx(s), @sword, 1, "nowhere", 1, 1, 1, 0, 0, 0, 0, 0, 0)

      refute_received {:floor, _, _, _, _}

      assert %Ctx{status: :ok, failures: [{:makeitem2, :unknown_item}]} =
               Dsl.makeitem2(ctx(s), 1, 1, "prontera", 1, 1, 1, 0, 0, 0, 0, 0, 0)

      refute_received {:floor, _, _, _, _}

      detached = %{ctx(s) | game_state: nil}

      assert {:script_end, %Ctx{status: {:error, :no_player}}} =
               catch_throw(Dsl.makeitem2(detached, @sword, 1, "this", 1, 1, 1, 0, 0, 0, 0, 0, 0))
    end

    @tag :capture_log
    test "makeitem identifies the drop unless the item id is negative", %{session: s} do
      Dsl.makeitem(ctx(s), @sword, 1, "prontera", 100, 120)
      assert_received {:floor, "prontera", [{@sword, 1, 101, 120, true}], 101, 120}

      Dsl.makeitem(ctx(s), -@sword, 1, "prontera", 100, 120, 1)
      assert_received {:floor, "prontera", [{@sword, 1, 101, 120, false}], 101, 120}

      Dsl.makeitem(ctx(s), -@potion, 2, "this", 10, 10)
      assert_received {:floor, "prontera", [{@potion, 2, 11, 10, true}], 11, 10}

      assert %Ctx{status: :ok, failures: [{:makeitem, :unknown_item}]} =
               Dsl.makeitem(ctx(s), 1, 1, "prontera", 1, 1)

      refute_received {:floor, _, _, _, _}
    end
  end

  describe "rentitem2/3" do
    test "grant one unit expiring after the seconds, any item type, with the attributes", %{
      session: s
    } do
      Dsl.rentitem2(ctx(s), @potion, 0, 0, 5, 1, 0, 0, 0, 0)

      assert_received {:script_apply, ^s,
                       {:give_item2, @potion, 1,
                        %{expire_seconds: 0, identify: 1, refine: 0, attribute: 0}}}

      Dsl.rentitem3(ctx(s), @sword, 60, 0, 4, 1, 0, 0, 0, 0, [%{id: 3, value: 1, param: 0}])

      assert_received {:script_apply, ^s,
                       {:give_item2, @sword, 1,
                        %{expire_seconds: 60, identify: 0, refine: 4, random_options: [_]}}}
    end

    test "plain rentitem rents to an account id's player and goes on for an offline one", %{
      session: s
    } do
      {:ok, target} = StubSession.start_link(self())

      stub(UnitRegistry, :get_char_id_by_account, fn
        200 -> {:ok, 2}
        _other -> {:error, :not_found}
      end)

      stub(UnitRegistry, :get_unit, fn :player, 2 ->
        {:ok, {PlayerState, %PlayerState{}, target}}
      end)

      assert %Ctx{status: :ok} = Dsl.give_item_rental(ctx(s), @potion, 30, 200)
      assert_received {:script_apply, ^target, {:give_item2, @potion, 1, %{expire_seconds: 30}}}

      assert %Ctx{status: :ok} = Dsl.give_item_rental(ctx(s), @potion, 30, 300)
      refute_received {:script_apply, _pid, _op}
    end

    test "an offline getitem target is skipped before the item is looked up", %{session: s} do
      stub(UnitRegistry, :get_char_id_by_account, fn _ -> {:error, :not_found} end)

      assert %Ctx{status: :ok} = Dsl.getitem2(ctx(s), 1, 1, 1, 0, 0, 0, 0, 0, 0, 300)
    end

    test "an offline target does nothing and the script goes on", %{session: s} do
      stub(UnitRegistry, :get_char_id_by_account, fn _ -> {:error, :not_found} end)

      assert %Ctx{status: :ok} = Dsl.rentitem2(ctx(s), @sword, 60, 1, 0, 0, 0, 0, 0, 0, 300)
      refute_received {:script_apply, _pid, _op}
    end

    @tag :capture_log
    test "a detached ctx with no target account ends the script", %{session: s} do
      detached = %{ctx(s) | game_state: nil, session_pid: nil}

      assert {:script_end, %Ctx{status: {:error, :no_player}}} =
               catch_throw(Dsl.rentitem2(detached, @sword, 60, 1, 0, 0, 0, 0, 0, 0))
    end
  end
end
