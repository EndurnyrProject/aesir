defmodule Aesir.ZoneServer.Mmo.Skills.LordKnight.LkHeadcrush do
  @moduledoc """
  Head Crush (LK_HEADCRUSH) delivers 100% plus 40% per level weapon damage.
  On a landed hit it may cause Bleeding, except against bosses, undead, and
  demons. Renewal Bleeding lasts 108 seconds; pre-renewal lasts 120 seconds.

  Both modes: a player's strike at a boss fails in the effect, once the SP is
  spent, with the plain skill failure; a monster's cast at a boss is refused
  before it starts.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 398,
    name: :lk_headcrush,
    shows_own_effect: true,
    display_name: "Head Crush",
    max_level: 5,
    duration2: [renewal: List.duplicate(108_000, 5), pre_renewal: List.duplicate(120_000, 5)],
    target_type: :target_enemy,
    damage_type: :damage,
    range: 4,
    sp_cost: List.duplicate(23, 5),
    after_cast_delay: List.duplicate(500, 5)

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @doc "A monster's cast at a boss is refused before it starts."
  @impl Active
  @spec validate(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  def validate(%PlayerState{}, _target, _level, _definition), do: :ok
  def validate(_caster, {:unit, target_id}, _level, _definition), do: check_boss(target_id)

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:failed, Active.caster(), :boss_immune} | {:error, atom()}
  def cast(%PlayerState{} = caster, {:unit, target_id} = target, level, definition) do
    if boss?(target_id),
      do: {:failed, caster, :boss_immune},
      else: strike(caster, target, level, definition)
  end

  def cast(caster, target, level, definition), do: strike(caster, target, level, definition)

  # A skill unit is no boss.
  defp check_boss(target_id) do
    case TargetResolver.resolve(target_id) do
      {:ok, _pid, _cell, :skill_unit} ->
        :ok

      {:ok, _pid, target, _type} ->
        if target.__struct__.is_boss?(target), do: {:error, :boss_immune}, else: :ok

      {:error, _reason} = error ->
        error
    end
  end

  defp boss?(target_id), do: check_boss(target_id) == {:error, :boss_immune}

  defp strike(caster, {:unit, target_id}, level, definition) do
    with :ok <-
           Combat.execute_skill_attack(caster, target_id,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: 100 + 40 * level,
             skip_crit: true,
             skip_range: true,
             notify_on_survive: {self(), __MODULE__, {target_id, level}}
           ),
         do: {:ok, caster}
  end

  @doc """
  Rolls Bleeding on a target a connected hit left alive, once its notice
  reaches the caster's session.
  """
  @impl Active
  def deferred({target_id, level}, caster), do: maybe_bleed(caster, target_id, level)

  defp maybe_bleed(caster, target_id, level) do
    with {:ok, target} <- Combat.resolve_combatant(target_id),
         true <- target.race not in [:undead, :demon],
         false <- undead_element?(target.element) do
      duration = if(GameMode.mode() == :renewal, do: 108_000, else: 120_000)

      _ =
        StatusInterpreter.apply_status(target.unit_type, target.unit_id, :sc_bleeding,
          val1: level,
          duration: duration,
          success_rate: 50,
          caster_id: caster.__struct__.get_unit_id(caster),
          source_type: caster.__struct__.get_unit_type(caster)
        )
    end

    :ok
  end

  defp undead_element?({:undead, _level}), do: true
  defp undead_element?(:undead), do: true
  defp undead_element?(_element), do: false
end
