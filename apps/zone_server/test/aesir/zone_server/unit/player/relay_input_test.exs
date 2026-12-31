defmodule Aesir.ZoneServer.Unit.Player.RelayInputTest do
  use ExUnit.Case, async: true

  alias Aesir.Net.MapLoaded
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.Relay

  test "neither form of MapLoaded queued behind export can enter the destination map" do
    relay = %Relay{
      character_id: 1,
      target: self(),
      target_ref: make_ref(),
      last_message_at: 0,
      reclaim: make_ref(),
      pending: nil
    }

    PlayerSession.handle_info({:message, %MapLoaded{}}, relay)
    PlayerSession.handle_info({:message, %MapLoaded{}, System.monotonic_time()}, relay)
    PlayerSession.handle_info({:logout, :taken_over}, relay)

    assert_received {:logout, :taken_over}
    refute_received {:message, _}
    refute_received {:message, _, _}
  end
end
