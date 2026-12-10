defmodule Aesir.ZoneServer.Mmo.Mechanics.MobSummonHitRuleTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.Renewal

  test "pre-renewal lets a player's side hit a Flora and a Marine Sphere off versus ground" do
    assert PreRenewal.player_side_hits_summon?(:flora)
    assert PreRenewal.player_side_hits_summon?(:sphere)
  end

  test "renewal keeps a player's side from hitting a Flora and a Marine Sphere off versus ground" do
    refute Renewal.player_side_hits_summon?(:flora)
    refute Renewal.player_side_hits_summon?(:sphere)
  end
end
