defmodule Aesir.ZoneServer.Mmo.Skills.Rogue.RgGangsterTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.ActionRequest
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    Catalog.reload()
  end

  test "Gangster Paradise is an iconless, unsaved status" do
    assert %{icon: nil, no_save: true} = Registry.get_definition(:sc_gangsterparadise)
  end

  test "sitting with another seated Rogue applies Gangster Paradise and standing clears it" do
    rogue = player(1)
    seated_rogue = player(2, :sitting)
    register(rogue)
    register(seated_rogue)

    assert {:noreply, sitting} =
             PacketHandler.handle_message(%ActionRequest{action: 2}, %{game_state: rogue})

    assert sitting.game_state.action_state == :sitting
    assert StatusStorage.has_status?(:player, 1, :sc_gangsterparadise)
    assert StatusStorage.has_status?(:player, 2, :sc_gangsterparadise)

    assert {:noreply, standing} =
             PacketHandler.handle_message(%ActionRequest{action: 3}, sitting)

    assert standing.game_state.action_state == :idle
    refute StatusStorage.has_status?(:player, 1, :sc_gangsterparadise)
    refute StatusStorage.has_status?(:player, 2, :sc_gangsterparadise)
  end

  test "sitting without another seated Rogue does not apply Gangster Paradise" do
    rogue = player(1)
    register(rogue)

    assert {:noreply, _sitting} =
             PacketHandler.handle_message(%ActionRequest{action: 2}, %{game_state: rogue})

    refute StatusStorage.has_status?(:player, 1, :sc_gangsterparadise)
  end

  describe "beside a protected pair, one of them out of reach" do
    # Rogue 2 sits one cell from the actor's cell and one from Rogue 3.
    setup do
      for {id, x} <- [{2, 101}, {3, 102}] do
        register(%{player(id, :sitting) | x: x})
        :ok = StatusStorage.apply_status(:player, id, :sc_gangsterparadise)
      end

      :ok
    end

    test "a Rogue not on the map yet is not counted, and ends only a protection left alone" do
      {:noreply, seated} = SitHandler.handle_sit(%{game_state: player(1)})
      assert seated.game_state.action_state == :sitting
      assert protected() == [2, 3]

      {:noreply, _standing} = SitHandler.handle_stand(seated)
      assert protected() == [2, 3]

      :ok = SpatialIndex.remove_player(3)
      {:noreply, _standing} = SitHandler.handle_stand(seated)
      assert protected() == [3]
    end

    test "a player without Slyness changes nothing" do
      untrained = put_in(player(1).stats.progression.learned_skills, %{1 => 3})
      register(untrained)

      {:noreply, seated} = SitHandler.handle_sit(%{game_state: untrained})
      assert protected() == [2, 3]
      {:noreply, _standing} = SitHandler.handle_stand(seated)
      assert protected() == [2, 3]
    end

    test "a forced stand changes nothing, for the Rogue forced up either" do
      register(player(1))
      {:noreply, seated} = SitHandler.handle_sit(%{game_state: player(1)})
      assert protected() == [1, 2, 3]

      :ok = SpatialIndex.remove_player(3)
      {:noreply, standing} = SitHandler.handle_force_stand(seated)
      assert standing.game_state.action_state == :idle
      assert protected() == [1, 2, 3]
    end
  end

  test "a Rogue not on the map yet protects the seated pair around its cell, not itself" do
    register(player(2, :sitting))
    register(player(3, :sitting))

    {:noreply, _seated} = SitHandler.handle_sit(%{game_state: player(1)})

    assert protected() == [2, 3]
  end

  test "a holder of Slyness and a Break counts a seated Rogue for the rest too" do
    both = put_in(player(1).stats.progression.learned_skills, %{223 => 1, 422 => 1})
    register(both)
    register(player(2, :sitting))

    {:noreply, seated} = SitHandler.handle_sit(%{game_state: both})

    assert seated.game_state.taekwon_rest
    assert protected() == [1, 2]
  end

  test "death leaves the protection of a Rogue that dies seated" do
    rogue = player(1)
    register(rogue)
    register(player(2, :sitting))
    {:noreply, _seated} = SitHandler.handle_sit(%{game_state: rogue})
    :ok = Interpreter.remove_on_death(:player, 1)
    assert protected() == [1, 2]
  end

  defp protected,
    do: for(id <- 1..3, StatusStorage.has_status?(:player, id, :sc_gangsterparadise), do: id)

  defp player(id, action_state \\ :idle) do
    player =
      put_in(PlayerState.new(character(id)).stats.progression.learned_skills, %{1 => 3, 223 => 1})

    %{player | action_state: action_state, pending_map_load: nil}
  end

  defp character(id) do
    %Character{
      id: id,
      account_id: id,
      name: "Rogue #{id}",
      last_map: "prontera",
      last_x: 100,
      last_y: 100,
      class: 12,
      base_level: 50,
      job_level: 50,
      sex: "M",
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10
    }
  end

  defp register(player) do
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
  end
end
