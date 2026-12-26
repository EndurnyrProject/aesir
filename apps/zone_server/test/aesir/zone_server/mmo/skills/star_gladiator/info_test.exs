defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.InfoTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Info
  alias Aesir.ZoneServer.Network.MessageRouter

  test "zero_class_is_not_reset" do
    Info.send_result(self(), :existing, :sun, 0)
    Info.reset(self())
    assert_received {:send, :gameplay, {:star_gladiator_info, first}}
    assert_received {:send, :gameplay, {:star_gladiator_info, second}}
    assert %{result: :EXISTING, slot: :SUN, designation: {:class_id, 0}} = first
    assert %{result: :RESET, slot: :NONE, designation: nil} = second
    assert MessageRouter.delivery_scope(first) == :owner_only
  end

  test "a confirmed map carries its canonical name, not a class" do
    Info.send_result(self(), :saved, :moon, "payon")
    assert_received {:send, :gameplay, {:star_gladiator_info, message}}
    assert %{result: :SAVED, slot: :MOON, designation: {:map_name, "payon"}} = message
  end
end
