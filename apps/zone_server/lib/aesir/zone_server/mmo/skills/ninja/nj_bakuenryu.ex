defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjBakuenryu do
  @moduledoc """
  Raging Fire Dragon (NJ_BAKUENRYU) drops a fire dragon on an enemy's cell,
  consuming a Flame Stone.

  At cast end the skill's effect shows on the target, then an invisible 5x5
  field is placed centred on the target's cell, each cell needing a line clear
  of walls to the caster. The field lives 100 ms: its first pass strikes every
  enemy standing on one of its cells once for `150 + 150 * level` percent fire
  magic, split into three equal divisions with the total floored to a multiple
  of three. Nothing is struck at placement. The stone is consumed whether or not
  any cell survived.

  A target that is gone, dead or on another map when the cast ends costs the SP
  and keeps the stone; so does a target fully immune to magic, which shows a
  miss. A player's cast at the Emperium is refused at cast end for the SP only.

  Renewal casts in 2 seconds of variable time plus 0.8 fixed, with a 0.5 second
  delay and a 0.3 second cooldown. Pre-renewal casts in 3 seconds with a
  2 second delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 536,
    name: :nj_bakuenryu,
    hit: :multi_hit,
    display_name: "Raging Fire Dragon",
    max_level: 5,
    requires: [],
    dummy_unit: true,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :fire,
    range: 9,
    hit_count: -3,
    cast_time: [renewal: List.duplicate(2000, 5), pre_renewal: List.duplicate(3000, 5)],
    fixed_cast_time: [renewal: List.duplicate(800, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(500, 5), pre_renewal: List.duplicate(2000, 5)],
    cooldown: [renewal: List.duplicate(300, 5), pre_renewal: []],
    sp_cost: [20, 25, 30, 35, 40],
    item_cost: [%{id: 7521, amount: 1}]

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Unit.Broadcast

  @behaviour Active
  @behaviour Ground

  @radius 2
  @interval 1_000
  @lifetime 100

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    attacker = caster.__struct__.to_combatant(caster)

    case primary(attacker, target) do
      {:ok, cell} ->
        show_effect(caster, target, cell, level, definition)
        place(caster, level, cell)

      {:immune, primary} ->
        MagicAttack.broadcast_magic_miss(attacker, primary, definition.id, level)
        {:ok, caster, :no_consume}

      :unreachable ->
        {:ok, caster, :no_consume}
    end
  end

  @doc "Percent of the caster's magic attack each enemy on the field takes."
  @spec skill_ratio(pos_integer()) :: pos_integer()
  def skill_ratio(level), do: 150 + 150 * level

  @impl Ground
  def on_place(%Group{center: center}) do
    {:ok,
     %{
       cells: Layout.square(center, @radius),
       state: %{},
       interval: @interval,
       duration: @lifetime,
       unit_range: 0,
       path_check: true,
       lifecycle_policy: %LifecyclePolicy{on_caster_death: :skip_action},
       announce: false
     }}
  end

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{} = group, _cell, refs) do
    case Combat.resolve_combatant(group.caster_type, group.caster_id) do
      {:ok, caster} ->
        enemies = SplashTargets.eligible(refs, caster)
        Enum.filter(refs, &(&1 in enemies))

      {:error, _reason} ->
        []
    end
  end

  @impl Ground
  def on_unit_hit(%Group{level: level} = group, _cell, {unit_type, target_id}, _now) do
    with {:ok, caster} <- Combat.resolve_combatant(group.caster_type, group.caster_id) do
      definition = definition()

      Combat.apply_skill_unit_damage(
        caster,
        unit_type,
        target_id,
        group.skill_id,
        level,
        definition.element,
        skill_ratio(level),
        hit_divisions: Definition.hit_count_at_level(definition, level)
      )
    end

    {:ok, group}
  end

  defp primary(%{map_name: map_name}, target) do
    with {:ok, _type, {x, y, ^map_name}} <- TargetResolver.resolve_target_position(target),
         {:ok, _pid, state, type} <- TargetResolver.resolve(target),
         :ok <- TargetResolver.ensure_targetable(state, type) do
      primary = state.__struct__.to_combatant(state)
      if MagicDefense.full_immunity?(primary), do: {:immune, primary}, else: {:ok, {x, y}}
    else
      _gone_or_dead -> :unreachable
    end
  end

  defp place(caster, level, cell) do
    case Unit.place(caster, :nj_bakuenryu, level, cell) do
      {:ok, _group} ->
        {:ok, caster}

      {:error, reason} ->
        if Unit.paid_refusal?(reason), do: {:ok, caster}, else: {:error, reason}
    end
  end

  defp show_effect(caster, target, {x, y}, level, definition) do
    Broadcast.to_in_range(caster.map_name, x, y, Config.view_range(), %SkillEffect{
      skill_id: definition.id,
      level: level,
      src_id: Caster.for(caster).id(caster),
      target_id: bare_id(target),
      result: 1
    })
  end

  defp bare_id({_type, id}), do: id
  defp bare_id(id), do: id
end
