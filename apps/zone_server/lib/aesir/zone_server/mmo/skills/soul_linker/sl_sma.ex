defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSma do
  @moduledoc """
  Esma (SL_SMA). Strikes once per level, each at 40% magic attack plus the
  caster's base level in percent.

  A player starts it only while Esma Ready is held, and is refused silently
  before any cost otherwise; the window may close during the cast. The cast's
  end closes it, on a refused target too. The target rule, the endowed element
  and Kaina's cut are `Skill.EsSpell`'s.

  Range 9, 8 SP per level and a 0.5 s delay. Renewal casts in 1.6 s plus 0.4 s
  fixed; classic in 2 s.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 469,
    name: :sl_sma,
    hit: :multi_hit,
    requires: [],
    status: :sc_sma,
    display_name: "Esma",
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :endowed,
    range: 9,
    hit_count: Enum.to_list(1..10),
    sp_cost: [8, 16, 24, 32, 40, 48, 56, 64, 72, 80],
    duration: List.duplicate(3_000, 10),
    cast_time: [renewal: List.duplicate(1_600, 10), pre_renewal: List.duplicate(2_000, 10)],
    fixed_cast_time: [renewal: List.duplicate(400, 10), pre_renewal: []],
    after_cast_delay: List.duplicate(500, 10)

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.EsSpell
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def begin_attempt(%PlayerState{character_id: id} = caster, _target, _level, definition) do
    if StatusStorage.has_status?(:player, id, definition.status),
      do: {:ok, caster},
      else: {:error, {:not_ok, :silent}}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def dynamic_cost(caster, _target, level, definition),
    do: EsSpell.cost(caster, level, definition)

  @impl Active
  def cast(caster, target, level, definition) do
    unless EsSpell.immune?(caster, target) do
      {type, id} = CastConditions.caster_ref(caster)
      StatusInterpreter.remove_status(type, id, definition.status)
    end

    %{progression: %{base_level: base_level}} = caster.__struct__.to_combatant(caster)

    EsSpell.cast(caster, target, level, definition, skill_ratio: 40 + base_level)
  end
end
