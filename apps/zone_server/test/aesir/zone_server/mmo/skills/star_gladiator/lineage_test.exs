defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.LineageTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.TestEtsSetup
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @tag :capture_log
  test "an unsuccessful class write publishes neither the new job nor a reset" do
    choices = %StarGladiator{feel_sun: "payon", hate_sun: 0}

    player =
      Aesir.ZoneServer.Unit.Player.PlayerState.new(
        Aesir.Factory.build(:character,
          id: 1000,
          account_id: 1000,
          class: 4047,
          job_level: 50,
          base_level: 90,
          sg_feel_sun: "payon",
          sg_hate_sun: 0
        )
      )

    UnitRegistry.register_player(player, self())
    state = %SessionState{game_state: player, connection_pid: self()}

    stub(CharacterPersistence, :update_character, fn _, attrs, [async: false] ->
      assert %{class: 4049, sg_feel_sun: nil, sg_hate_sun: nil} = attrs
      {:error, :unavailable}
    end)

    assert {:error, :unavailable} = ProgressionHandler.apply_job_change(4049, state)
    assert {:ok, {_, current, _}} = UnitRegistry.get_unit(:player, player.character_id)
    assert current.stats.progression.job_id == 4047
    assert current.star_gladiator == choices
    refute_received {:send, _, {_, %Aesir.Net.SpriteChange{}}}
  end
end
