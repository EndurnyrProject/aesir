defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjSuiton do
  @moduledoc """
  Hidden Water (NJ_SUITON). A tickless square water field of radius 1, 1, 1, 2,
  2, 2, 3, 3, 3, 4 by level, lasting `15 + 5 * (level - 1)` seconds, with cells
  that need a clear path to the caster. Placing it first clears the caster's
  element fields (Volcano, Deluge, Violent Gale, Land Protector, Hidden Water,
  Crimson Fire Formation) and never inherits their time. The Ice Stone is spent
  even when every cell is refused.

  Every unit stepping onto a cell without Hidden Water gets it for the field's
  whole lifetime, penalized on a versus map or when it is an enemy of the
  field; hiding units are skipped, and a field whose caster is no longer in
  play grants nothing. Leaving the field ends it.

  Renewal: a 2.4 s cast plus 0.6 s fixed and a 2 s after-cast delay.
  Pre-renewal: a 3 s cast. Both cost 15 to 42 SP.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 538,
    name: :nj_suiton,
    shows_own_effect: true,
    requires: [],
    display_name: "Hidden Water",
    max_level: 10,
    target_type: :ground,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    element: :water,
    unit_duration: Enum.map(1..10, &(15_000 + 5_000 * (&1 - 1))),
    duration: Enum.map(1..10, &(15_000 + 5_000 * (&1 - 1))),
    duration2: Enum.map(1..10, &(15_000 + 5_000 * (&1 - 1))),
    sp_cost: Enum.map(1..10, &(15 + 3 * (&1 - 1))),
    cast_time: [renewal: List.duplicate(2_400, 10), pre_renewal: List.duplicate(3_000, 10)],
    fixed_cast_time: [renewal: List.duplicate(600, 10), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(2_000, 10), pre_renewal: []],
    item_cost: [%{id: 7522, amount: 1}],
    ignore_hovering: true,
    status: :sc_suiton

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skills.Sage.ElementField
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Ground

  @radius {1, 1, 1, 2, 2, 2, 3, 3, 3, 4}

  @impl Ground
  @spec on_place(Group.t()) :: {:ok, Ground.placement()}
  def on_place(%Group{center: center, level: level}) do
    cells = Layout.square(center, elem(@radius, level - 1))

    {:ok,
     %{
       cells: cells,
       cell_attrs: Map.new(cells, &{&1, %{flags: [:consumable_water]}}),
       state: %{},
       interval: 1_000,
       duration: 15_000 + 5_000 * (level - 1),
       path_check: true,
       lifecycle_policy: %{
         ElementField.policy()
         | family_clear: :always,
           on_caster_death: :skip_action
       }
     }}
  end

  @impl Ground
  @spec schedule(Group.t(), (pos_integer() -> non_neg_integer())) :: {:ok, Group.t()}
  def schedule(%Group{} = group, _rng), do: {:ok, %{group | next_tick_at: nil}}

  @impl Ground
  @spec on_interval(Group.t(), integer()) :: {:ok, Group.t()}
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  @spec field_support(Group.t()) :: map()
  def field_support(%Group{} = group) do
    %{
      status_type: :sc_suiton,
      params: &params(group, {&1, &2}),
      grants?: fn _mover -> caster_present?(group) end,
      target?: fn _target -> true end
    }
  end

  @doc """
  Whether a unit entering the field takes its penalty: on a versus map anyone,
  the caster and its party included; elsewhere only an enemy of the caster.
  """
  @spec penalized?(Group.t(), {atom(), integer()}) :: boolean()
  def penalized?(%Group{map_name: map_name} = group, target),
    do: MapFlags.versus?(map_name) or enemy?(group, target)

  defp params(%Group{level: level} = group, target) do
    penalty = if penalized?(group, target), do: 1, else: 0
    [level: level, val1: level, val2: penalty]
  end

  defp caster_present?(%Group{caster_type: caster_type, caster_id: caster_id}),
    do: match?({:ok, _unit}, UnitRegistry.get_unit(caster_type, caster_id))

  defp enemy?(%Group{caster_type: caster_type, caster_id: caster_id} = group, {type, id}) do
    with {:ok, {_module, caster, _pid}} <- UnitRegistry.get_unit(caster_type, caster_id),
         {:ok, {_module, target, _pid}} <- UnitRegistry.get_unit(type, id) do
      enemy_of_field?(group, caster, target)
    else
      _unavailable -> false
    end
  end

  defp enemy_of_field?(%Group{caster_type: :player} = group, caster, target),
    do: Targeting.validate_field_target(group, caster, target) == :ok

  defp enemy_of_field?(%Group{caster_type: :mob}, caster, target),
    do: Targeting.validate_enemy(caster, target) == :ok

  defp enemy_of_field?(%Group{}, _caster, _target), do: false
end
