defmodule Aesir.ZoneServer.Unit.Player.CombatCalculations do
  @moduledoc """
  Player-specific combat calculation implementation.

  ## Key Features

  - Equipment and status effect integration
  - Job bonus calculations
  - Base stat effectiveness calculations
  - Multi-source modifier aggregation
  """

  @behaviour Aesir.ZoneServer.Unit.CombatCalculations

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator

  @typedoc "Player stats structure used for calculations"
  @type player_stats :: Stats.t()

  @doc "Calculates player HIT under the active ruleset."
  @impl true
  @spec calculate_hit(player_stats()) :: integer()
  def calculate_hit(%Stats{} = stats) do
    passive_hit = stats.modifiers |> Map.get(:passive, %{}) |> Map.get(:hit, 0)

    values = %{
      dex: Stats.get_effective_stat(stats, :dex),
      luk: Stats.get_effective_stat(stats, :luk),
      con: Stats.get_effective_stat(stats, :con),
      base_level: stats.progression.base_level,
      flat_bonus:
        Stats.get_status_modifier(stats, :hit) +
          Stats.get_equipment_modifier(stats, :hit) + passive_hit
    }

    Mechanics.player_formulas().hit(values)
  end

  @doc "Calculates player FLEE under the active ruleset without map-specific adjustments."
  @impl true
  @spec calculate_flee(player_stats()) :: integer()
  def calculate_flee(%Stats{} = stats), do: calculate_flee(stats, nil)

  @doc "Calculates player FLEE under the active ruleset and map context."
  @spec calculate_flee(player_stats(), String.t() | nil) :: integer()
  def calculate_flee(%Stats{} = stats, map_name) do
    values = %{
      agi: Stats.get_effective_stat(stats, :agi),
      luk: Stats.get_effective_stat(stats, :luk),
      con: Stats.get_effective_stat(stats, :con),
      base_level: stats.progression.base_level,
      flat_bonus: Stats.get_equipment_modifier(stats, :flee) + Passives.flee_bonus(stats)
    }

    base_flee = Mechanics.player_formulas().flee(values)

    adjusted_flee =
      if is_binary(map_name) and
           (Rules.active?(map_name) or MapFlags.get(map_name, :battleground)),
         do: base_flee - div(base_flee * 20, 100),
         else: base_flee

    flee = adjusted_flee + Stats.get_status_modifier(stats, :flee)
    rate = stats.modifiers |> Map.get(:status_effects, %{}) |> Map.get(:flee_rate, 0)
    flee = flee + div(flee * rate, 100)

    blind_rate =
      stats.modifiers |> Map.get(:status_effects, %{}) |> Map.get(:blind_accuracy_rate, 0)

    flee = flee - div(flee * blind_rate, 100)
    flee |> max(1) |> min(32_767)
  end

  @doc "Calculates player perfect dodge under the active ruleset."
  @impl true
  @spec calculate_perfect_dodge(player_stats()) :: integer()
  def calculate_perfect_dodge(%Stats{} = stats) do
    values = %{luk: Stats.get_effective_stat(stats, :luk)}

    Mechanics.player_formulas().perfect_dodge(values) +
      Stats.get_status_modifier(stats, :perfect_dodge) +
      Stats.get_equipment_modifier(stats, :perfect_dodge)
  end

  @doc """
  Calculates player ASPD

  Includes weapon type bonuses, AGI scaling, and equipment modifiers.
  """
  @impl true
  @spec calculate_aspd(player_stats()) :: integer()
  def calculate_aspd(%Stats{} = stats) do
    Calculator.calculate_aspd(stats)
  end

  @doc """
  Calculates player base attack

  ## Formula
  Base: (STR * 2) + (DEX / 5) + (LUK / 3) + base_level/4
  Final: base_atk + weapon_atk + mastery_bonus + equipment_bonuses
  """
  @impl true
  @spec calculate_base_attack(player_stats()) :: integer()
  def calculate_base_attack(%Stats{} = stats) do
    effective_str = Stats.get_effective_stat(stats, :str)
    effective_dex = Stats.get_effective_stat(stats, :dex)
    effective_luk = Stats.get_effective_stat(stats, :luk)
    base_level = stats.progression.base_level

    base_atk =
      effective_str * 2 + div(effective_dex, 5) + div(effective_luk, 3) + div(base_level, 4)

    base_atk + Stats.get_status_modifier(stats, :atk)
  end

  @doc """
  Calculates player defense stat.

  Includes both hard defense (equipment) and soft defense (VIT-based).
  """
  @impl true
  @spec calculate_defense(player_stats()) :: integer()
  def calculate_defense(%Stats{} = stats) do
    effective_vit = Stats.get_effective_stat(stats, :vit)

    # Hard defense from equipment/base stats
    hard_def = Stats.get_status_modifier(stats, :def)

    # Soft defense: VIT + VIT/2
    soft_def = effective_vit + div(effective_vit, 2)

    hard_def + soft_def
  end
end
