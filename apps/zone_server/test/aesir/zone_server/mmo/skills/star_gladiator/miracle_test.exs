defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.MiracleTest do
  use ExUnit.Case, async: false
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Miracle
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @id 7111
  setup :setup_ets_tables

  setup do
    MapFlags.reload()
    :ok
  end

  test "only a connected counter stage rolls, once per attack and not per division" do
    register(4047, 46)
    hit(0, 1, 1)
    OnHitEffects.after_hit(%{}, 100)
    refute_received {:draw, _}
    hit(100, 2, 1)
    assert_received {:draw, 20_000}
    refute_received {:draw, _}
    refute Miracle.active?(@id)
    hit(100, 1, 46, :magic)
    assert_received {:draw, 20_000}
    assert_received {:draw, 46}
    refute_received {:draw, _}
    assert Miracle.active?(@id)
  end

  test "AGI 92 halves the chance after the first draw" do
    register(4047, 92)
    hit(100, 1, 47)
    assert_received {:draw, 92}
    refute Miracle.active?(@id)
    hit(100, 1, 46)
    assert Miracle.active?(@id)
  end

  test "the wrong class and a prohibited map skip both draws" do
    register(4046, 1)
    hit(100, 1, 1)
    register(4047, 1)
    MapFlags.set_runtime("prontera", :nosunmoonstarmiracle, true)
    hit(100, 1, 1)
    refute_received {:draw, _}
  end

  test "one icon, independent links: death takes Spirit and warp takes Miracle" do
    register(4047, 46)
    hit(100, 1, 1)
    held = StatusStorage.get_status(:player, @id, :sc_miracle)
    assert held.expires_at - held.started_at == 3_600_000
    refute SoulLink.held?({:player, @id}, :star_gladiator)

    assert :ok =
             Interpreter.apply_status(:player, @id, :sc_spirit,
               val1: 1,
               val2: 448,
               duration: 150_000
             )

    assert SoulLink.held?({:player, @id}, :star_gladiator)
    assert [_] = StatusDisplay.active_icons(:player, @id)
    Interpreter.remove_on_death(:player, @id)
    assert Miracle.active?(@id)
    assert [%{total_ms: 3_600_000}] = StatusDisplay.active_icons(:player, @id)
    Interpreter.remove_on_map_change(:player, @id)
    refute Miracle.active?(@id)
  end

  defp register(job, agi) do
    player =
      PlayerState.new(%Character{
        id: @id,
        account_id: @id,
        name: "Sky",
        class: job,
        base_level: 50,
        job_level: 1,
        agi: agi,
        hp: 100,
        sp: 11,
        last_map: "prontera",
        last_x: 100,
        last_y: 100
      })

    :ok = UnitRegistry.register_player(player, self())
  end

  defp hit(damage, first, second, kind \\ :weapon) do
    flag = BattleFlags.build(kind, :short, kind == :magic)
    event = EquipProcDispatch.event(flag, damage, %{}, divisions: 5, target_survives?: false)

    draw = fn bound ->
      send(self(), {:draw, bound})
      if bound == 20_000, do: first, else: second
    end

    OnHitEffects.counter_stage(
      build(:player_combatant, unit_id: @id),
      build(:mob_combatant),
      event,
      attack_flag: flag,
      miracle_draw: draw
    )
  end
end
