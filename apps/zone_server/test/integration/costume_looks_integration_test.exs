defmodule Aesir.ZoneServer.Integration.CostumeLooksIntegrationTest do
  @moduledoc """
  A worn costume item through live sessions: an observer sees it put on, hidden
  by its owner's setting, and the setting is saved.
  """
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.EquipItem
  alias Aesir.Net.PlayerSettingRequest
  alias Aesir.Net.PlayerSettingState
  alias Aesir.Net.SpriteChange
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  # Costume Valkyrie Circlet, T Valkyrie Feather Band.
  @costumes %{renewal: 5_909, pre_renewal: 19_506}

  test "an observer sees a costume put on and then hidden, and the setting is saved" do
    {:ok, costume} = Items.by_id(Map.fetch!(@costumes, GameMode.mode()))
    character = insert(:character, base_level: 99)

    observer = start_player_session(map_name: "prontera", position: {151, 150})

    wearer =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    id = wearer.character.id

    assert eventually(fn ->
             observer.character.id in get_player_state(wearer.pid).visible_players
           end)

    PlayerSession.give_item(wearer.pid, costume, 1)
    assert eventually(fn -> costume_index(wearer, costume) != nil end)
    flush_packets()

    simulate_incoming_message(wearer.pid, %EquipItem{
      index: PlayerState.client_index(costume_index(wearer, costume)),
      position: EquipLocation.location_bit(:costume_head_top)
    })

    # One for the wearer, one for the observer.
    assert head_top_looks(id) == [costume.view, costume.view]

    simulate_incoming_message(wearer.pid, %PlayerSettingRequest{
      setting: :PLAYER_SETTING_HIDE_COSTUMES,
      enabled: true
    })

    assert_packet_sent_with(PlayerSettingState, fn setting ->
      assert setting.setting == :PLAYER_SETTING_HIDE_COSTUMES
      assert setting.enabled
    end)

    assert head_top_looks(id) == [0, 0]
    assert eventually(fn -> Repo.get!(Character, id).hide_costumes end)
  end

  defp costume_index(wearer, costume) do
    Enum.find_value(get_player_state(wearer.pid).inventory, fn {index, row} ->
      if row.nameid == costume.id, do: index
    end)
  end

  defp head_top_looks(id) do
    top = LookType.head_top()
    for %{gid: ^id, type: ^top, val: view} <- collect_packets_of_type(SpriteChange), do: view
  end
end
