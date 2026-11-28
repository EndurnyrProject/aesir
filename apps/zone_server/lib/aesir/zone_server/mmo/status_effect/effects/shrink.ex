defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Shrink do
  @moduledoc """
  Shrink (SC_SHRINK). The shield-gated toggle applied by CR_SHRINK; on its own it
  changes nothing and only augments a successful Guard block, driven from the Guard
  block hook through `maybe_stun_attacker/4`.

  Renewal: a blocked attacker is stunned half of the time, at the blocked skill's
  level, for that skill's `Duration2` at its level (0 for a normal attack, which
  the stun defense lengthens to 500 ms). Pre-renewal: a
  blocked attacker is pushed 2 cells away 5% per Guard level of the time. The
  status is a permanent, unsaved toggle dropped when the shield is unequipped.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_shrink,
    no_dispel: true,
    no_clear_buff: false,
    no_save: true,
    permanent: true,
    properties: [:buff],
    flags: [:remove_on_unequip_shield],
    icon: :cr_shrink

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition, as: SkillDefinition
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrShrink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit

  @stun_chance 50

  @doc """
  Reacts to `guarder` blocking a weapon hit from `attacker` with Guard at
  `guard_level`; `skill` is the blocked hit's `{skill_id, skill_level}`, both
  nil for a normal attack.

  A no-op unless the guarding unit currently holds Shrink. Renewal stuns the
  attacker half of the time for the blocked skill's `Duration2`; pre-renewal
  pushes it two cells away from the guarder 5% per Guard level of the time.
  """
  @spec maybe_stun_attacker(
          {Unit.unit_type(), integer()},
          {Unit.unit_type(), integer()},
          pos_integer(),
          {integer() | nil, integer() | nil}
        ) :: :ok
  def maybe_stun_attacker({guarder_type, guarder_id} = guarder, attacker, guard_level, skill) do
    if StatusStorage.get_status(guarder_type, guarder_id, :sc_shrink) do
      case GameMode.mode() do
        :renewal -> maybe_stun(guarder, attacker, skill)
        :pre_renewal -> maybe_push(guarder, attacker, guard_level)
      end
    end

    :ok
  end

  defp maybe_stun({guarder_type, guarder_id}, {attacker_type, attacker_id}, {skill_id, level}) do
    StatusInterpreter.apply_status(attacker_type, attacker_id, :sc_stun,
      val1: level || 0,
      duration: duration2(skill_id, level),
      success_rate: @stun_chance,
      caster_id: guarder_id,
      source_type: guarder_type
    )
  end

  defp duration2(skill_id, level) when is_integer(skill_id) and is_integer(level) do
    case Catalog.by_id(skill_id) do
      {:ok, definition} -> SkillDefinition.duration2_at_level(definition, level)
      :error -> 0
    end
  end

  defp duration2(_skill_id, _level), do: 0

  defp maybe_push(guarder, {attacker_type, attacker_id}, guard_level) do
    with true <- :rand.uniform(100) <= 5 * guard_level,
         {:ok, _type, {x, y, _map_name}} <- TargetResolver.resolve_target_position(guarder) do
      Combat.knockback(attacker_type, attacker_id, x, y, CrShrink.definition().knockback)
    end
  end
end
