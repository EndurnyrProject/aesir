defmodule Aesir.ZoneServer.Mmo.Skill.Caster do
  @moduledoc """
  Identity, geometry and vital updates shared by skill casters.
  """

  alias Aesir.ZoneServer.Mmo.Skill.CastTime
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Berserk
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Memorize
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Npc.SkillCaster
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @type kind :: :player | :homunculus | :mob | :npc
  @typedoc "Runtime snapshots recognized by caster dispatch (shallow to keep caller contracts small)."
  @type state :: %PlayerState{} | %HomunculusState{} | %MobState{} | %SkillCaster{}

  @callback kind() :: kind()
  @callback provides() :: [Aesir.ZoneServer.Mmo.Skill.Requirement.t()]
  @callback id(state()) :: integer()
  @callback unit_type(state()) :: Aesir.ZoneServer.Unit.unit_type()
  @callback position(state()) :: {String.t(), integer(), integer()}
  @callback attack_range(state()) :: non_neg_integer()
  @callback broadcast_source(state()) ::
              integer() | {Aesir.ZoneServer.Unit.unit_type(), integer()}
  @callback sp(state()) :: non_neg_integer()
  @callback deduct_sp(state(), non_neg_integer()) :: state()

  @doc """
  Runs the caster's cast-start effects (statuses reacting to the start of a
  skill cast) for a cast resolving instantly, before its effect. Optional.
  """
  @callback on_cast_start(state(), integer()) :: state()

  @doc """
  Settles the caster's own state after a skill effect that executed a skill
  attack, given the caster state the effect started from. Optional; a caster
  with nothing to settle omits it.
  """
  @callback on_skill_attack(state(), state(), Aesir.ZoneServer.Mmo.Skill.Definition.t()) ::
              state()

  @optional_callbacks on_cast_start: 2, on_skill_attack: 3

  @doc "Applies the returned cast-time reactions to the caster's own statuses once."
  @spec apply_cast_reactions(state(), [CastTime.reaction()]) :: state()
  def apply_cast_reactions(caster, []), do: caster

  def apply_cast_reactions(caster, reactions) do
    adapter = __MODULE__.for(caster)
    type = adapter.unit_type(caster)
    id = adapter.id(caster)

    Enum.each(reactions, fn
      :consume_memorize -> Memorize.consume_charge(type, id)
      :end_suffragium -> StatusInterpreter.remove_status(type, id, :sc_suffragium)
    end)

    case caster do
      %PlayerState{} -> __MODULE__.Player.refresh_after_cast_reactions(caster)
      _other -> caster
    end
  end

  @doc """
  Sets a living player's or mob's HP in the snapshot returned to its cast handler.

  Requests below 1 do nothing and the result is capped at maximum HP. Raising
  HP bypasses healing restrictions. Lowering HP is passive and can end Berserk.
  The owning session must commit the returned snapshot.
  """
  @spec set_hp(PlayerState.t(), integer()) :: PlayerState.t()
  @spec set_hp(MobState.t(), integer()) :: MobState.t()
  def set_hp(%PlayerState{action_state: action, stats: stats} = caster, requested)
      when action != :dead and requested > 0 do
    case stats do
      %{current_state: %{hp: current} = vitals, derived_stats: %{max_hp: cap}}
      when current > 0 ->
        hp = min(requested, cap)
        Berserk.end_on_hp_loss(:player, caster.character_id, current, hp)
        %{caster | stats: %{stats | current_state: %{vitals | hp: hp}}}

      _dead_or_uninitialized ->
        caster
    end
  end

  def set_hp(%MobState{is_dead: false, hp: current} = caster, requested)
      when current > 0 and requested > 0 do
    hp = min(requested, caster.calculated.max_hp)
    Berserk.end_on_hp_loss(:mob, caster.instance_id, current, hp)
    %{caster | hp: hp}
  end

  def set_hp(%PlayerState{} = caster, _requested), do: caster
  def set_hp(%MobState{} = caster, _requested), do: caster

  @spec for(struct()) :: module()
  def for(%PlayerState{}), do: __MODULE__.Player
  def for(%HomunculusState{}), do: __MODULE__.Homunculus
  def for(%MobState{}), do: __MODULE__.Mob
  def for(%SkillCaster{}), do: SkillCaster

  def for(%module{}) do
    raise ArgumentError, "unsupported skill caster struct: #{inspect(module)}"
  end

  @spec for_kind(kind()) :: module()
  def for_kind(:player), do: __MODULE__.Player
  def for_kind(:homunculus), do: __MODULE__.Homunculus
  def for_kind(:mob), do: __MODULE__.Mob
  def for_kind(:npc), do: SkillCaster

  def for_kind(other) do
    raise ArgumentError, "unsupported caster kind: #{inspect(other)}"
  end
end
