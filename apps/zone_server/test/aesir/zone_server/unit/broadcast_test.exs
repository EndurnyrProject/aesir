defmodule Aesir.ZoneServer.Unit.BroadcastTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.ChatLine
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  describe "recipients of this node" do
    setup :setup_ets_tables

    test "a player registered here is reached once, whatever the directory says" do
      id = System.unique_integer([:positive])
      other = start_supervised!({Agent, fn -> nil end})
      player = %PlayerState{character_id: id, account_id: id, character_name: "Here#{id}"}
      :ok = DirectoryHelpers.register_player(player, other)
      :ok = UnitRegistry.register_player(player, self())

      assert :ok = Broadcast.to_player(id, %ChatLine{text: "here"})
      assert_received {:"$gen_cast", {:send_packet, %ChatLine{text: "here"}}}
      refute_received {:"$gen_cast", _cast}
    end

    test "a map the placement does not know is served here" do
      map = "local_fixture_#{System.unique_integer([:positive])}"
      near = System.unique_integer([:positive])
      :ok = UnitRegistry.register_player(%PlayerState{character_id: near}, self())
      SpatialIndex.add_player(near, 10, 10, map)

      assert :ok = Broadcast.to_in_range(map, 12, 10, 3, %ChatLine{text: "near"})
      assert_received {:"$gen_cast", {:send_packet, %ChatLine{text: "near"}}}

      assert :ok =
               Broadcast.to_in_range(map, 12, 10, 3, %ChatLine{text: "near"}, exclude_id: near)

      assert :ok = Broadcast.to_in_range(map, 20, 10, 3, %ChatLine{text: "far"})
      refute_received {:"$gen_cast", _cast}
    end
  end

  describe "delivery privacy" do
    for packet <- [%Aesir.Net.HomunculusResult{}, %Aesir.Net.HomunculusPrivateState{}],
        {path, call} <- [
          to_players: quote(do: Broadcast.to_players([], unquote(Macro.escape(packet)))),
          to_in_range:
            quote(
              do: Broadcast.to_in_range("privacy_test", 1, 1, 14, unquote(Macro.escape(packet)))
            ),
          to_visible_players:
            quote(
              do:
                Broadcast.to_visible_players(
                  build(:player_state),
                  unquote(Macro.escape(packet))
                )
            )
        ] do
      test "#{path} rejects #{inspect(packet.__struct__)}" do
        assert_raise ArgumentError, "owner-only messages cannot use generic broadcasts", fn ->
          unquote(call)
        end
      end
    end
  end

  describe "mob despawn pub/sub" do
    test "publish reaches a subscriber despite the .gat suffix mismatch" do
      # Players subscribe with the bare map name; mobs publish with the ".gat"
      # suffix. Both must resolve to the same topic.
      Broadcast.subscribe_mob_despawns("broadcast_test_map")
      Broadcast.publish_mob_despawn("broadcast_test_map.gat", 4242)

      assert_receive {:mob_despawned, 4242}
    end

    test "subscribers only get despawns for their own map" do
      Broadcast.subscribe_mob_despawns("broadcast_test_map_a")
      Broadcast.publish_mob_despawn("broadcast_test_map_b.gat", 99)

      refute_receive {:mob_despawned, 99}
    end
  end
end
