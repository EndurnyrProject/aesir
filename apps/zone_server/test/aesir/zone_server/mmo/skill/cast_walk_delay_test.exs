defmodule Aesir.ZoneServer.Mmo.Skill.CastWalkDelayTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.CastPacing
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @now 10_000

  defp held(caster, skill, level) do
    {:ok, definition} = Catalog.by_name(skill)
    CastPacing.hold_walk(caster, definition, level, @now).walk_delay_until
  end

  test "a cast holds the walk 300 ms plus the skill's own delay" do
    player = build(:player_state)

    assert held(player, :al_blessing, 10) == @now + 300
    assert held(player, :cr_grandcross, 10) == @now + 1_300
    assert held(player, :cg_arrowvulcan, 1) == @now + 2_300
    assert held(player, :gs_desperado, 1) == @now + 1_300

    assert Enum.map(1..5, &(held(player, :mo_fingeroffensive, &1) - @now)) ==
             [300, 500, 700, 900, 1_100]
  end

  @tag game_mode: :renewal
  test "renewal Sonic Blow has no delay of its own" do
    assert held(build(:player_state), :as_sonicblow, 10) == @now + 300
  end

  @tag game_mode: :pre_renewal
  test "classic Sonic Blow holds the walk 2 s more" do
    assert held(build(:player_state), :as_sonicblow, 10) == @now + 2_300
  end

  test "a cast never shortens a hold under way, and Running holds nothing" do
    player = PlayerState.apply_walk_delay(build(:player_state), 5_000, @now)

    assert held(player, :al_blessing, 1) == @now + 5_000

    standing = build(:player_state)
    assert held(standing, :tk_run, 1) == standing.walk_delay_until
  end
end
