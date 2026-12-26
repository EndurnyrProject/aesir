defmodule Aesir.ZoneServer.Unit.Player.CostumesTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.PlayerSettingRequest
  alias Aesir.Net.PlayerSettingState
  alias Aesir.Net.SpriteChange
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Player.Costumes
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpawnView
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # Item id => {locations worn, sprite}.
  @items %{
    90_301 => {[:head_top, :head_mid], 11},
    90_302 => {[:head_low], 12},
    90_303 => {[:garment], 13},
    90_311 => {[:costume_head_top], 21},
    90_312 => {[:costume_head_mid, :costume_head_low], 22},
    90_313 => {[:costume_garment], 23},
    90_314 => {[:costume_head_top], 0}
  }
  @ordinary [90_301, 90_302, 90_303]
  @nocostume_map "costumes_test_nocostume"

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = MapFlags.set_runtime(@nocostume_map, :nocostume, true)

    stub(ItemManagement, :get_item_by_id, fn id ->
      case @items do
        %{^id => {locations, view}} ->
          {:ok,
           %ItemDefinition{
             id: id,
             aegis_name: "COSTUME_TEST_#{id}",
             name: "Costume Test #{id}",
             type: :armor,
             locations: locations,
             view: view
           }}

        _other ->
          {:error, :item_not_found}
      end
    end)

    :ok
  end

  describe "the looks others see" do
    test "a costume replaces the look of each slot it covers and leaves the others" do
      assert looks(@ordinary) == {11, 0, 12, 13}

      # The ordinary top-and-mid headgear does not reappear on the mid.
      assert looks([90_311 | @ordinary]) == {21, 0, 12, 13}

      # A costume over two slots shows on the higher and clears the lower.
      assert looks([90_312, 90_313 | @ordinary]) == {11, 22, 0, 23}
    end

    test "a costume without a sprite still covers the ordinary headgear" do
      assert looks([90_314 | @ordinary]) == {0, 0, 12, 13}
    end

    test "a nocostume map or a player hiding costumes shows the ordinary equipment" do
      worn = [90_311, 90_312, 90_313 | @ordinary]

      assert looks(worn) == {21, 22, 0, 23}
      assert looks(worn, map_name: @nocostume_map) == {11, 0, 12, 13}
      assert looks(worn, hide_costumes: true) == {11, 0, 12, 13}
    end
  end

  test "the looks saved are those shown, a script's set look first" do
    worn = [90_311, 90_312, 90_313 | @ordinary]
    head = fn player -> player |> Costumes.worn_looks() |> Map.drop([:weapon, :shield]) end

    costumed = %{head_top: 21, head_mid: 22, head_bottom: 0, robe: 23}
    ordinary = %{head_top: 11, head_mid: 0, head_bottom: 12, robe: 13}

    assert head.(player(worn)) == costumed
    assert head.(player(worn, map_name: @nocostume_map)) == ordinary
    assert head.(player(worn, hide_costumes: true)) == ordinary
    assert head.(player(worn, head_mid: 31, robe: 32)) == %{costumed | head_mid: 31, robe: 32}
  end

  test "putting a costume on sends its look, and nothing on a nocostume map" do
    stub(InventoryOps, :apply_change, fn _id, _old, new, _change -> {:ok, new} end)
    costume = %InventoryItem{id: 1, nameid: 90_311, amount: 1, identify: 1}
    character = %Character{id: 77_101, name: "Wearer", base_level: 99, class: 0}
    player = %{PlayerState.new(character) | inventory: %{0 => costume}, pending_map_load: nil}

    for {map, expected} <- [{"prontera", [{LookType.head_top(), 21}]}, {@nocostume_map, []}] do
      state = session(%{player | map_name: map})
      bit = EquipLocation.location_bit(:costume_head_top)

      {:noreply, worn} = EquipmentHandler.handle_equip(0, bit, state)

      assert worn.game_state.inventory[0].equip == bit
      assert sent_looks() == expected
    end
  end

  describe "the hide costumes setting" do
    test "is saved, redraws only the changed looks for everyone and is confirmed" do
      test_pid = self()

      stub(CharacterPersistence, :update_character, fn _id, fields, _opts ->
        send(test_pid, {:saved, fields})
        :ok
      end)

      stub(Broadcast, :to_visible_players, fn _state, %SpriteChange{} = look, _opts ->
        send(test_pid, {:observed, look.type, look.val})
        :ok
      end)

      state = session(player([90_311 | @ordinary]))
      top = LookType.head_top()

      hidden = set_hidden(state, true)
      assert hidden.game_state.hide_costumes
      assert_received {:saved, %{hide_costumes: true}}
      assert_received {:observed, ^top, 11}
      assert sent_looks() == [{top, 11}]
      assert_received {:send, :gameplay, {:player_setting_state, setting}}

      assert setting == %PlayerSettingState{
               setting: :PLAYER_SETTING_HIDE_COSTUMES,
               enabled: true
             }

      shown = set_hidden(hidden, false)
      refute shown.game_state.hide_costumes
      assert_received {:observed, ^top, 21}
      assert sent_looks() == [{top, 21}]
    end

    test "is restored from the character" do
      character = %Character{id: 77_102, name: "Hider", class: 0, hide_costumes: true}
      assert PlayerState.new(character).hide_costumes
    end
  end

  describe "a map load" do
    setup do
      stub(SkillUnitManager, :snapshot_for, fn _id, _map, _x, _y, _range -> MapSet.new() end)
      :ok
    end

    test "sends the owner the looks the map draws" do
      worn = player([90_311 | @ordinary])

      looks = fn top ->
        [
          {LookType.head_bottom(), 12},
          {LookType.head_mid(), 0},
          {LookType.head_top(), top},
          {LookType.robe(), 13}
        ]
      end

      Costumes.send_looks(self(), %{worn | map_name: @nocostume_map})
      assert sent_looks() == looks.(11)

      Costumes.send_looks(self(), worn)
      assert sent_looks() == looks.(21)

      Costumes.send_looks(self(), player(@ordinary))
      assert sent_looks() == []
    end

    test "tells the client the saved setting at login" do
      character = %Character{id: 77_103, name: "Hider", class: 0, hide_costumes: true}
      state = session(%{PlayerState.new(character) | map_name: "prontera", x: 150, y: 150})

      {:noreply, _loaded} = PacketHandler.handle_message(%MapLoaded{}, state)

      assert_received {:send, :gameplay, {:player_setting_state, %{enabled: true}}}
    end
  end

  defp set_hidden(state, hidden?) do
    request = %PlayerSettingRequest{setting: :PLAYER_SETTING_HIDE_COSTUMES, enabled: hidden?}
    {:noreply, state} = PacketHandler.handle_message(request, state)
    state
  end

  defp looks(items, attrs \\ []) do
    spawn = SpawnView.build(player(items, attrs))
    {spawn.accessory3, spawn.accessory2, spawn.accessory, spawn.robe}
  end

  defp player(items, attrs \\ []) do
    character = %Character{
      id: System.unique_integer([:positive]),
      name: "Wearer",
      class: 0,
      last_map: "prontera"
    }

    player = PlayerState.new(character)

    rows =
      for id <- items do
        {locations, _view} = Map.fetch!(@items, id)
        equip = EquipLocation.location_atoms_to_bitmask(locations)
        %InventoryItem{id: id, nameid: id, amount: 1, identify: 1, equip: equip}
      end

    stats = %{player.stats | equipment: Stats.equipment_from_inventory(rows)}
    struct!(%{player | stats: stats, pending_map_load: nil}, attrs)
  end

  defp session(player) do
    :ok = UnitRegistry.register_player(player, self())
    build(:session_state, game_state: player, connection_pid: self())
  end

  defp sent_looks do
    receive do
      {:send, _channel, {:sprite_change, %SpriteChange{} = look}} ->
        [{look.type, look.val} | sent_looks()]
    after
      0 -> []
    end
  end
end
