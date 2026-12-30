defmodule Aesir.ZoneServer.Unit.Player.SavedPointTest do
  @moduledoc """
  Where a player comes back: every save of its position writes the save point
  for a dead player or one on a `nosave` map, and its cell otherwise.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence

  @save_point {"geffen", 120, 100}

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    test = self()

    stub(CharacterPersistence, :update_position, fn _id, x, y, map ->
      send(test, {:position, {map, x, y}})
      {:ok, %Character{}}
    end)

    stub(CharacterPersistence, :update_position, fn _id, x, y, map, async: true ->
      send(test, {:position, {map, x, y}})
      :ok
    end)

    stub(CharacterPersistence, :update_looks, fn _id, _looks -> {:ok, %Character{}} end)
    stub(StatusPersistence, :save_statuses, fn _id -> :ok end)
    stub(SkillCooldownPersistence, :save_cooldowns, fn _player -> :ok end)
    :ok
  end

  for path <- [:walk_end, :cast_stop, :logout] do
    describe "the position saved at a #{path}" do
      @describetag path: path

      test "is the cell of a living player", %{path: path} do
        assert saved(path, map_name: "prontera") == {"prontera", 150, 151}
      end

      test "is the save point of a dead player", %{path: path} do
        assert saved(path, map_name: "prontera", action_state: :dead) == @save_point
      end

      test "is the save point on a nosave map", %{path: path} do
        assert saved(path, map_name: "aldeg_cas01") == @save_point
      end
    end
  end

  defp saved(path, attrs) do
    {map, x, y} = @save_point
    base = [x: 150, y: 151, save_map: map, save_x: x, save_y: y, party_id: 0, guild_id: 0]
    player = build(:player_state, Keyword.merge(base, attrs))

    save(path, build(:session_state, game_state: player, connection_monitor_ref: make_ref()))

    assert_received {:position, position}
    refute_received {:position, _}
    position
  end

  defp save(:walk_end, state),
    do: {:noreply, _} = PlayerSession.handle_info({:movement, :movement_completed}, state)

  defp save(:cast_stop, state),
    do: {:noreply, _} = PlayerSession.handle_info({:movement, :cast_walk_stopped}, state)

  defp save(:logout, state), do: :ok = PlayerSession.terminate(:normal, state)
end
