defmodule Aesir.ZoneServer.Mmo.Homunculus.Stats do
  @moduledoc """
  Mode-aware stat derivation for original and evolved Homunculi.

  Durable maximum HP and SP are retained as raw growth values. Passive bonuses
  and transient status modifiers are applied only to the returned runtime
  snapshot, so repeated derivation cannot compound them.

  Primary stats come from the held status entries applied to the base stats in
  the non-player stat order (`PrimaryStats`), not from the aggregated modifier
  map, so steps such as Blessing's halving see only the statuses before them.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Homunculus.Catalog
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.StatusEffect.PrimaryStats
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.WalkSpeed
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState

  @brain_surgery 8003
  @adamantium_skin 8007
  @instruction_change 8015

  @lif_classes [6001, 6005]
  @amistr_classes [6002, 6006]
  @vanilmirth_classes [6004, 6008]

  @instruction_str [1, 1, 3, 4, 4]
  @instruction_int [1, 2, 2, 4, 5]

  @typedoc "Status modifier values already aggregated for this Homunculus."
  @type modifiers :: %{optional(atom()) => number()}

  @doc """
  Derives effective resources, primary stats, combat values, and passive
  regeneration rates from the aggregated status `modifiers` and the held
  status entries.
  """
  @spec recompute(HomunculusState.t(), modifiers(), [StatusEntry.t()]) :: HomunculusState.t()
  def recompute(%HomunculusState{} = state, modifiers \\ %{}, statuses \\ [])
      when is_map(modifiers) and is_list(statuses) do
    state = ensure_raw_maxima(state)
    brain = passive_rank(state, @brain_surgery, @lif_classes)
    skin = passive_rank(state, @adamantium_skin, @amistr_classes)
    instruct = passive_rank(state, @instruction_change, @vanilmirth_classes)

    base = base_stats(state, instruct)
    effective = effective_stats(base, statuses)

    max_hp =
      (state.raw_max_hp + div(state.raw_max_hp * 2 * skin, 100) + modifier(modifiers, :max_hp))
      |> maximum(modifier(modifiers, :max_hp_rate))

    max_sp =
      (state.raw_max_sp + div(state.raw_max_sp * brain, 100))
      |> maximum(modifier(modifiers, :max_sp_rate))

    inputs = %{
      level: state.level,
      base_attack_delay_ms: state.raw_attack_delay_ms,
      raw: base_stats(state, 0),
      base: base,
      effective: effective,
      skin_rank: skin,
      modifiers:
        Map.new(
          [
            :batk,
            :batk_rate,
            :watk,
            :matk,
            :def,
            :mdef,
            :hit,
            :flee,
            :aspd_fixed_max,
            :aspd_assncross,
            :aspd_rate,
            :aspd_rate_max,
            :hom_attack_delay_cut,
            :powerup_hit_rate,
            :blind_accuracy_rate
          ],
          &{&1, modifier(modifiers, &1)}
        )
    }

    %{combat_stats: combat, attack_delay_ms: delay} =
      Mechanics.homunculus_formulas().derive(inputs)

    combat =
      Map.merge(combat, %{
        hp_regen_rate: 5 * skin,
        sp_regen_rate: 3 * brain,
        hp_regen_tick_rate: modifier(modifiers, :hp_regen_tick_rate),
        sp_regen_tick_rate: modifier(modifiers, :sp_regen_tick_rate)
      })

    combat =
      cond do
        Enum.any?(statuses, &(&1.type == :sc_berserk)) -> %{combat | soft_mdef: 0}
        Enum.any?(statuses, &(&1.type == :sc_ska)) -> %{combat | soft_mdef: 90}
        true -> combat
      end

    %{
      state
      | str: effective.str,
        agi: effective.agi,
        vit: effective.vit,
        int: effective.int,
        dex: effective.dex,
        luk: effective.luk,
        hp: min(state.hp, max_hp),
        max_hp: max_hp,
        sp: min(state.sp, max_sp),
        max_sp: max_sp,
        attack_delay_ms: delay,
        combat_stats: combat
    }
  end

  @doc "Returns Brain Surgery's Healing Touch recovery bonus for later skill application."
  @spec healing_touch_bonus_rate(HomunculusState.t()) :: non_neg_integer()
  def healing_touch_bonus_rate(%HomunculusState{} = state) do
    2 * passive_rank(state, @brain_surgery, @lif_classes)
  end

  @doc "Returns Instruction Change's learned rank for original and evolved Vanilmirth."
  @spec instruction_change_rank(HomunculusState.t() | nil) :: non_neg_integer()
  def instruction_change_rank(nil), do: 0

  def instruction_change_rank(%HomunculusState{} = state) do
    passive_rank(state, @instruction_change, @vanilmirth_classes)
  end

  @doc "Returns the learned passive rank only for the matching species and form."
  @spec passive_rank(HomunculusState.t(), pos_integer(), [pos_integer()]) :: non_neg_integer()
  def passive_rank(%HomunculusState{} = state, skill_id, base_classes)
      when is_integer(skill_id) and is_list(base_classes) do
    case Catalog.by_id(state.class_id) do
      {:ok, %{base_class_id: base_class_id}} when is_integer(base_class_id) ->
        learned_rank(state.learned_skills, skill_id, base_class_id in base_classes)

      _wrong_species ->
        0
    end
  end

  defp learned_rank(skills, skill_id, true) do
    case Map.get(skills, skill_id, 0) do
      rank when is_integer(rank) and rank > 0 -> rank
      _unlearned -> 0
    end
  end

  defp learned_rank(_skills, _skill_id, false), do: 0

  @doc """
  The Homunculus's walk speed: its owner's speed through its own statuses
  (`WalkSpeed.calculate/3`).

  In renewal every owner speed change reaches the Homunculus, so the owner's
  current speed is used. In pre-renewal the Homunculus copies its owner's speed
  only when its own stats are recalculated (call, level, skill, evolution, a
  speed status of its own), which is `owner_walk_speed`.
  """
  @spec walk_speed(HomunculusState.t(), modifiers(), pos_integer()) :: pos_integer()
  def walk_speed(%HomunculusState{} = homunculus, modifiers, owner_walk_speed) do
    base =
      case GameMode.mode() do
        :renewal -> owner_walk_speed
        :pre_renewal -> homunculus.owner_walk_speed
      end

    WalkSpeed.calculate(base, modifiers)
  end

  defp ensure_raw_maxima(%HomunculusState{raw_max_hp: nil, raw_max_sp: nil} = state) do
    %{
      state
      | raw_max_hp: state.max_hp,
        raw_max_sp: state.max_sp,
        raw_str: state.str,
        raw_agi: state.agi,
        raw_vit: state.vit,
        raw_int: state.int,
        raw_dex: state.dex,
        raw_luk: state.luk,
        raw_attack_delay_ms: state.attack_delay_ms
    }
  end

  defp ensure_raw_maxima(%HomunculusState{} = state), do: state

  defp base_stats(state, instruct) do
    %{
      str: state.raw_str + ranked(@instruction_str, instruct),
      agi: state.raw_agi,
      vit: state.raw_vit,
      int: state.raw_int + ranked(@instruction_int, instruct),
      dex: state.raw_dex,
      luk: state.raw_luk
    }
  end

  defp effective_stats(base, statuses) do
    held = Map.new(statuses, &{&1.type, &1})
    mode = GameMode.mode()
    Map.new(base, fn {stat, value} -> {stat, PrimaryStats.calculate(stat, value, held, mode)} end)
  end

  defp maximum(value, rate), do: max(div(value * (100 + rate), 100), 1)

  defp ranked(_values, 0), do: 0
  defp ranked(values, rank), do: Enum.at(values, rank - 1, 0)
  defp modifier(modifiers, key), do: modifiers |> Map.get(key, 0) |> trunc()
end
