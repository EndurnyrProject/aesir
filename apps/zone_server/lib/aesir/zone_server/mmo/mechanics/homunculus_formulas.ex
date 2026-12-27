defmodule Aesir.ZoneServer.Mmo.Mechanics.HomunculusFormulas do
  @moduledoc """
  Numeric stat derivation for original and evolved Homunculi.

  Raw stats precede passives, base stats include passives, and effective stats
  include transient modifiers. Implementations perform no lookups or random
  draws. Weapon endpoints describe a half-open normal-attack interval.
  """

  @typedoc "Whole stats at one stage of derivation."
  @type stats :: %{
          str: integer(),
          agi: integer(),
          vit: integer(),
          int: integer(),
          dex: integer(),
          luk: integer()
        }

  @typedoc """
  Already aggregated stat-derivation modifiers, not damage-stage rates. `batk`
  and `batk_rate` are the status ATK stages, `watk` the status weapon ATK and
  `matk` the flat status MATK. The strongest quicken is `aspd_fixed_max` in
  renewal and `aspd_rate_max`, in percent, in classic. `aspd_assncross` and
  `aspd_rate` are renewal's Assassin Cross of Sunset and percent attack speed. `hom_attack_delay_cut` is
  the attack speed potion, a percentage of the delay in renewal and milliseconds
  in classic, where a status slowdown makes it negative.
  """
  @type modifiers :: %{
          optional(
            :batk
            | :batk_rate
            | :watk
            | :matk
            | :def
            | :mdef
            | :hit
            | :flee
            | :aspd_fixed_max
            | :aspd_assncross
            | :aspd_rate
            | :aspd_rate_max
            | :hom_attack_delay_cut
            | :powerup_hit_rate
            | :blind_accuracy_rate
          ) => integer()
        }

  @typedoc "Captured numeric inputs with species eligibility resolved by the caller."
  @type input :: %{
          level: non_neg_integer(),
          base_attack_delay_ms: pos_integer(),
          raw: stats(),
          base: stats(),
          effective: stats(),
          skin_rank: non_neg_integer(),
          modifiers: modifiers()
        }

  @typedoc "Combat values with display percent distinct from authoritative critical chance."
  @type combat_stats :: %{
          atk: integer(),
          atk_min: integer(),
          atk_max: integer(),
          def: integer(),
          def_vit_share: integer(),
          soft_def: integer(),
          mdef: integer(),
          soft_mdef: integer(),
          hit: integer(),
          flee: integer(),
          matk: integer(),
          matk_min: integer(),
          matk_max: integer(),
          critical: integer(),
          critical_rate: 0,
          perfect_dodge: 0
        }

  @typedoc "A mode's combat values before the shared accuracy, MATK and critical finish."
  @type mode_combat_stats :: %{
          atk: integer(),
          atk_min: integer(),
          atk_max: integer(),
          def: integer(),
          def_vit_share: integer(),
          soft_def: integer(),
          mdef: integer(),
          soft_mdef: integer(),
          hit: integer(),
          flee: integer(),
          matk: integer()
        }

  @typedoc "Derived combat snapshot and attack delay, without resource or persistence changes."
  @type result :: %{combat_stats: combat_stats(), attack_delay_ms: pos_integer()}

  @doc "Derives the mode's combat snapshot from captured stat stages."
  @callback derive(input()) :: result()

  @doc """
  Status DEF before the VIT share: the base DEF plus the flat status DEF. The
  percent status steps run per hit, and the VIT share is added after them.
  """
  @spec status_def(integer(), modifiers()) :: integer()
  def status_def(base_def, modifiers), do: base_def + Map.get(modifiers, :def, 0)

  @doc """
  The hard DEF share of the status-adjusted VIT, already stored as a signed
  16-bit value (`PrimaryStats`), against the base VIT read the same way.
  """
  @spec def_vit_share(integer(), integer()) :: integer()
  def def_vit_share(vit, vit), do: 0

  def def_vit_share(base_vit, effective_vit) do
    <<base::signed-16>> = <<base_vit::16>>
    div(effective_vit, 5) - div(base, 5)
  end

  @doc "A weapon bound plus the flat status weapon ATK, held to `0..65_535`."
  @spec status_watk(integer(), modifiers()) :: non_neg_integer()
  def status_watk(bound, modifiers), do: clamp_ushort(bound + Map.get(modifiers, :watk, 0))

  @doc false
  @spec finish(mode_combat_stats(), input(), integer()) :: result()
  def finish(combat, input, attack_delay) do
    hit = combat.hit + div(combat.hit * Map.get(input.modifiers, :powerup_hit_rate, 0), 100)
    blind_rate = Map.get(input.modifiers, :blind_accuracy_rate, 0)
    matk = clamp_ushort(combat.matk + Map.get(input.modifiers, :matk, 0))

    combat =
      Map.merge(combat, %{
        hit: (hit - div(hit * blind_rate, 100)) |> max(1) |> min(32_767),
        flee: max(combat.flee - div(combat.flee * blind_rate, 100), 1),
        matk: matk,
        matk_min: matk,
        matk_max: matk,
        critical: 1 + div(input.effective.luk, 3),
        critical_rate: 0,
        perfect_dodge: 0
      })

    %{combat_stats: combat, attack_delay_ms: attack_delay |> max(100) |> min(8_000)}
  end

  defp clamp_ushort(value), do: value |> max(0) |> min(65_535)
end
