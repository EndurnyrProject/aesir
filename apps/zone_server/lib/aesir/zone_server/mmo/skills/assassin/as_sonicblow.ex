defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicblow do
  @moduledoc """
  Sonic Blow (AS_SONICBLOW). One katar strike split into eight equal hits
  (the total is floored to a multiple of eight), stunning
  10 plus 2 per level percent of the time, for 16 to 34 SP at 1 cell.

  Renewal: 200% plus 100% per level, half again below half HP; Sonic Acceleration
  adds 90% of the hit rate and 90% of the damage after defense; a 4.5 s stun and
  a 1 s cooldown with no delay.
  Pre-renewal: 300% plus 50% per level; Sonic Acceleration adds a tenth of the
  ratio and half of the hit rate; a 5 s stun and a 2 s delay with no cooldown.

  Under the Assassin link the damage before defense grows by 100%, or by 25%
  when the player stands on a GvG map (castles included, siege or not). Outside
  GvG and battleground maps the link also doubles the stun chance and halves the
  delay.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 136,
    name: :as_sonicblow,
    hit: :multi_hit,
    requires: [],
    display_name: "Sonic Blow",
    ignore_status_delay: true,
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :damage,
    range: 1,
    hit_count: -8,
    sp_cost: Enum.to_list(16..34//2),
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(2_000, 10)],
    after_cast_walk_delay: [renewal: [], pre_renewal: List.duplicate(2_000, 10)],
    cooldown: [renewal: List.duplicate(1_000, 10), pre_renewal: []],
    duration: [renewal: List.duplicate(4_500, 10), pre_renewal: List.duplicate(5_000, 10)],
    duration2: [renewal: List.duplicate(4500, 10), pre_renewal: List.duplicate(5000, 10)],
    require_weapon: [:katar]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell, as: SkillUnitCell
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicaccel
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  def validate(%PlayerState{}, _target, _level, _definition), do: :ok

  def validate(%MobState{}, _target, _level, _definition), do: :ok
  def validate(_caster, _target, _level, _definition), do: {:error, :invalid_caster}

  @impl Active
  def cast(caster, {:unit, target_ref}, level, definition) do
    with {:ok, _pid, target, target_type} <- TargetResolver.resolve(target_ref) do
      below_half? = below_half?(target)
      accelerated? = accelerated?(caster)

      opts = [
        skill_id: definition.id,
        skill_level: level,
        skill_ratio: {:running, &skill_ratio(level, below_half?, accelerated?, &1)},
        accelerated: accelerated?,
        acceleration: acceleration(),
        status_damage_rate: link_damage_rate(caster),
        hit_divisions: Definition.hit_count_at_level(definition, level),
        skip_crit: true,
        skip_range: true,
        notify_on_survive: {self(), __MODULE__, {target_type, unit_id(target_ref), level}}
      ]

      with :ok <- Combat.execute_sonic_blow_attack(caster, target_ref, opts), do: {:ok, caster}
    end
  end

  @doc "Rolls the stun once a connected hit's survival notice reaches the caster's session."
  @impl Active
  def deferred({target_type, target_id, level}, caster) do
    apply_stun(caster, target_type, target_id, level, definition())
  end

  @impl Active
  def after_cast_delay_base(caster, base, _definition),
    do: if(link_favoured?(caster, caster.map_name), do: base / 2, else: base)

  @doc """
  The weapon ratio, from the `running` one the status adds (Over Thrust) already
  joined. Renewal: 100% plus 100% per level more, then half again against a target
  below half HP (Sonic Acceleration's damage comes after defense). Pre-renewal:
  200% plus 50% per level more, then a tenth again with Sonic Acceleration.
  """
  @spec skill_ratio(pos_integer(), boolean(), boolean(), integer()) :: integer()
  def skill_ratio(level, below_half?, accelerated?, running \\ 100) do
    case GameMode.mode() do
      :renewal ->
        ratio = running + 100 + 100 * level
        if below_half?, do: ratio + div(ratio, 2), else: ratio

      :pre_renewal ->
        ratio = running + 200 + 50 * level
        if accelerated?, do: ratio + div(ratio, 10), else: ratio
    end
  end

  # What Sonic Acceleration adds to the attack; the classic damage share already
  # sits in the ratio.
  defp acceleration do
    case GameMode.mode() do
      :renewal -> [hit_rate_bonus_pct: 90, post_defense_rate: 90]
      :pre_renewal -> [hit_rate_bonus_pct: 50]
    end
  end

  defp accelerated?(%PlayerState{stats: stats}),
    do: Stats.skill_level(stats, AsSonicaccel.definition().id) > 0

  defp accelerated?(_caster), do: false

  defp below_half?(%{stats: %{current_state: %{hp: hp}, derived_stats: %{max_hp: max_hp}}}),
    do: hp < div(max_hp, 2)

  defp below_half?(%MobState{hp: hp, calculated: calculated}),
    do: hp < div(calculated.max_hp, 2)

  defp below_half?(%HomunculusState{hp: hp, max_hp: max_hp}), do: hp < div(max_hp, 2)
  defp below_half?(%SkillUnitCell{}), do: false

  defp link_damage_rate(caster) do
    cond do
      not linked?(caster) -> 0
      MapFlags.gvg2?(caster.map_name) -> 25
      true -> 100
    end
  end

  # The link's stun and delay bonuses hold only outside GvG and battleground maps.
  defp link_favoured?(caster, map) do
    linked?(caster) and not MapFlags.gvg2?(map) and not MapFlags.get(map, :battleground)
  end

  defp linked?(%PlayerState{character_id: id}), do: SoulLink.held?({:player, id}, :assassin)
  defp linked?(_caster), do: false

  defp stun_chance(caster, target, level),
    do:
      if(link_favoured?(caster, stun_map(caster, target)),
        do: 20 + 4 * level,
        else: 10 + 2 * level
      )

  # The caster may have warped since the hit landed, so the target's map counts.
  defp stun_map(caster, {type, id}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, %{map_name: map}, _pid}} -> map
      _gone -> caster.map_name
    end
  end

  defp apply_stun(caster, target_type, target_id, level, definition) do
    {source_type, caster_id} = caster_ref(caster)

    _ =
      StatusInterpreter.apply_status(target_type, target_id, :sc_stun,
        val1: level,
        duration: Definition.table_at_level(definition.duration, level),
        success_rate: stun_chance(caster, {target_type, target_id}, level),
        caster_id: caster_id,
        source_type: source_type
      )

    :ok
  end

  defp caster_ref(%PlayerState{character_id: caster_id}), do: {:player, caster_id}
  defp caster_ref(%MobState{instance_id: caster_id}), do: {:mob, caster_id}

  defp unit_id({_unit_type, unit_id}), do: unit_id
  defp unit_id(unit_id), do: unit_id
end
