defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.ComfortTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgMoonComfort
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgStarComfort
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgSunComfort
  alias Aesir.ZoneServer.Mmo.StatusEffect.Defense
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "monsters use the same snapshot in their calculated stats" do
    mob = build(:mob_state, instance_id: 991, map_name: "prontera", hp: 100)
    UnitRegistry.register_unit(:mob, 991, MobState, mob, self())
    stats = MobState.get_stats(mob)
    sum = stats.base_level + stats.dex + stats.luk

    for module <- [SgSunComfort, SgMoonComfort, SgStarComfort] do
      assert {:ok, _} = module.cast(mob, :self, 4, module.definition())
    end

    held =
      for status <- [:sc_sun_comfort, :sc_moon_comfort, :sc_star_comfort],
          do: StatusStorage.get_status(:mob, 991, status)

    buffs = MobFormulas.recalculate(mob, held, ~w(Def2 Flee Aspd), GameMode.mode())
    assert buffs.def2 == mob.base.def2 + div(sum, 2)
    assert buffs.flee == mob.base.flee + div(sum, 10)
    assert buffs.aspd_rate == mob.base.aspd_rate - sum
  end

  test "classic Star competes with quicken instead of stacking" do
    if GameMode.mode() == :pre_renewal do
      stats = build(:player_state, stats: %{progression: %{job_id: 4047}}).stats

      speed = fn effects ->
        Calculator.calculate_aspd(put_in(stats.modifiers.status_effects, effects))
      end

      assert speed.(%{comfort_rate: 153, aspd_rate_max: 30}) == speed.(%{aspd_rate_max: 30})
      assert speed.(%{comfort_rate: 153, aspd_rate_max: 10}) == speed.(%{comfort_rate: 153})
      assert speed.(%{comfort_rate: 153}) > speed.(%{})
    end
  end

  test "Miracle permits the start, not a second decision at completion" do
    player =
      build(:player_state,
        map_name: "prontera",
        stats: %{
          progression: %{base_level: 80},
          base_stats: %{dex: 50, luk: 23},
          combat_stats: %CombatStats{}
        }
      )

    id = player.character_id
    UnitRegistry.register_player(player, self())
    definition = SgSunComfort.definition()
    assert {:error, :failed} = SgSunComfort.begin_attempt(player, :self, 4, definition)
    StatusStorage.apply_status(:player, id, :sc_miracle, duration: 60_000)
    assert {:ok, _} = SgSunComfort.begin_attempt(player, :self, 4, definition)
    Interpreter.remove_status(:player, id, :sc_miracle)

    for module <- [SgSunComfort, SgMoonComfort, SgStarComfort] do
      assert {:ok, _} = module.cast(player, :self, 4, module.definition())
    end

    sun = StatusStorage.get_status(:player, id, :sc_sun_comfort)
    assert sun.expires_at - sun.started_at == 320_000

    assert Defense.calculate(:def2, 20, Defense.index([sun]), %{
             unit_type: :player,
             mode: GameMode.mode(),
             vit: 10
           }) == 96

    UnitRegistry.update_unit_state(:player, id, put_in(player.stats.base_stats.dex, 99))
    bonuses = ModifierCalculator.get_all_modifiers(:player, id)
    assert bonuses.flee == 15

    if GameMode.mode() == :renewal,
      do: assert(bonuses.aspd_rate == 12),
      else: assert(bonuses.comfort_rate == 153)

    Interpreter.remove_on_map_change(:player, id)
    refute StatusStorage.has_status?(:player, id, :sc_sun_comfort)
    refute StatusStorage.has_status?(:player, id, :sc_star_comfort)
    refute StatusStorage.has_status?(:player, id, :sc_moon_comfort)
  end
end
