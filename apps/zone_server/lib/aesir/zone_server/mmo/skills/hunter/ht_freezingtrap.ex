defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtFreezingtrap do
  @moduledoc """
  Freezing Trap (HT_FREEZINGTRAP), a Water weapon trap.

  The first enemy within one cell sets it off: a Water weapon strike hits every
  enemy within one cell of that enemy and freezes each one it connects with for
  3 s per level. Renewal: the strike ignores flee and the trap costs two traps.
  Pre-renewal: flee applies and it costs one trap.

  The freeze starts the trapper's attack motion plus 100 ms after the blast.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 121,
    name: :ht_freezingtrap,
    shows_own_effect: true,
    no_reiteration: true,
    no_footset: true,
    unit_range: 1,
    is_trap: true,
    ignore_atk_card: [renewal: false, pre_renewal: true],
    requires: [],
    display_name: "Freezing Trap",
    max_level: 5,
    duration2: [3000, 6000, 9000, 12_000, 15_000],
    target_type: :ground,
    damage_type: :damage,
    ignore_flee: [renewal: true, pre_renewal: false],
    damage_kind: :weapon,
    element: :water,
    range: 3,
    splash_radius: 1,
    hit_interval: 1_000,
    unit_duration: [150_000, 120_000, 90_000, 60_000, 30_000],
    sp_cost: [10, 10, 10, 10, 10],
    item_cost: [renewal: [%{id: 1065, amount: 2}], pre_renewal: [%{id: 1065, amount: 1}]],
    damage_splash: true

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @behaviour Ground
  @freeze_durations [3_000, 6_000, 9_000, 12_000, 15_000]

  @impl Ground
  @spec on_place(Group.t()) :: {:ok, Ground.placement()}
  def on_place(%Group{center: center, level: level} = group) do
    definition = definition()

    {:ok,
     %{
       cells: [center],
       state: Trap.place_state(level, %{dex: 0, int: 0, base_level: 0}, group),
       interval: definition.hit_interval,
       duration: Definition.table_at_level(definition.unit_duration, level),
       unit_range: 1,
       visibility: Trap.visibility(:ht_freezingtrap)
     }}
  end

  @impl Ground
  @spec on_interval(Group.t(), integer()) :: {:ok, Group.t()}
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  @spec unit_targets(Group.t(), Ground.cell(), [{atom(), integer()}]) :: [{atom(), integer()}]
  def unit_targets(%Group{} = group, _cell, refs), do: Trap.unit_targets(group, refs)

  @impl Ground
  @spec on_unit_hit(Group.t(), Ground.cell(), {atom(), integer()}, integer()) :: {:ok, Group.t()}
  def on_unit_hit(%Group{} = group, _cell, {type, id}, now) do
    if Trap.armed?(group), do: fire(group, type, id, now), else: {:ok, group}
  end

  defp fire(group, mover_type, mover_id, now) do
    map_name = group.map_name

    with {:ok, caster} <- Trap.resolve_caster(group),
         {:ok, {x, y, ^map_name}} <- SpatialIndex.get_unit_position(mover_type, mover_id) do
      definition = definition()

      caster
      |> execute_splash({x, y}, definition.splash_radius, group,
        skill_id: definition.id,
        skill_level: group.level,
        skill_ratio: 100,
        element: :water,
        ignore_flee: GameMode.mode() == :renewal,
        skip_crit: true,
        typed_results: true,
        shoot_range_los: true,
        notify_on_survive: Trap.notice(group, __MODULE__, group.level),
        display_type: :splash
      )

      {:ok, Trap.spring(group, now)}
    else
      _ -> {:ok, group}
    end
  end

  defp execute_splash(caster, center, radius, %Group{caster_type: :player} = group, opts),
    do: SkillAttack.execute_field_splash_attack(caster, center, radius, group, opts)

  defp execute_splash(caster, center, radius, %Group{caster_type: :mob}, opts),
    do:
      SkillAttack.execute_splash_attack(
        caster,
        center,
        radius,
        Keyword.put(opts, :delivery, :unit)
      )

  @doc """
  Freezes a target the blast connected with and left alive, once the notice
  reaches the placer's session: the freeze starts the trapper's attack motion
  plus 100 ms after it.
  """
  @spec deferred({pos_integer(), {atom(), integer()}}, struct()) :: :ok
  def deferred({level, {unit_type, unit_id}}, caster) do
    _ =
      StatusInterpreter.apply_status(unit_type, unit_id, :sc_freeze,
        val1: level,
        duration: Enum.at(@freeze_durations, level - 1),
        caster_id: caster.__struct__.get_unit_id(caster),
        source_type: caster.__struct__.get_unit_type(caster),
        start_delay: Trap.amotion(caster) + 100
      )

    :ok
  end
end
