defmodule Aesir.ZoneServer.Gm.Commands.RentitemTest do
  use Aesir.DataCase, async: true

  import Mimic

  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Gm.Commands.Rentitem
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  defp ctx, do: %{game_state: %PlayerState{character_name: "GmChar"}, connection_pid: self()}

  test "name" do
    assert Rentitem.name() == "rentitem"
  end

  test "grants a rental item to self through the script seam" do
    item_def = %{name: "Rental Sword"}
    pid = self()

    expect(ItemManagement, :get_item_by_id, fn 1_201 -> {:ok, item_def} end)

    expect(PlayerSession, :script_apply, fn ^pid, {:give_item_rental, 1_201, 3_600, []}, done ->
      done.({:ok, %PlayerState{}})
    end)

    assert :ok = Rentitem.execute(["1201", "3600"], ctx())

    assert_received {:"$gen_cast",
                     {:send_packet,
                      %ChatNotice{kind: :INFO, text: "Rented 3600s Rental Sword to GmChar"}}}
  end

  test "zero seconds return usage" do
    assert {:error, "Usage: @rentitem <item_id> <seconds> [target]"} =
             Rentitem.execute(["1201", "0"], ctx())
  end

  test "negative seconds return usage" do
    assert {:error, "Usage: @rentitem <item_id> <seconds> [target]"} =
             Rentitem.execute(["1201", "-1"], ctx())
  end

  test "non-rentable item returns an error" do
    item_def = %{name: "Red Potion"}
    pid = self()

    expect(ItemManagement, :get_item_by_id, fn 501 -> {:ok, item_def} end)

    expect(PlayerSession, :script_apply, fn ^pid, {:give_item_rental, 501, 60, []}, done ->
      done.({:error, :not_rentable})
    end)

    assert :ok = Rentitem.execute(["501", "60"], ctx())

    assert_received {:"$gen_cast",
                     {:send_packet, %ChatNotice{kind: :ERROR, text: "Item is not rentable"}}}
  end

  test "offline integer target returns an error" do
    expect(ItemManagement, :get_item_by_id, fn 1_201 -> {:ok, %{name: "Rental Sword"}} end)

    assert {:error, "Player not online"} =
             Rentitem.execute(["1201", "60", "#{System.unique_integer([:positive])}"], ctx())
  end

  test "unknown name target returns an error" do
    expect(ItemManagement, :get_item_by_id, fn 1_201 -> {:ok, %{name: "Rental Sword"}} end)

    assert {:error, "Player not online"} = Rentitem.execute(["1201", "60", "Nobody"], ctx())
  end
end
