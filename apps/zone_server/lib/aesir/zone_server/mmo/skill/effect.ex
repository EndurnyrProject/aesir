defmodule Aesir.ZoneServer.Mmo.Skill.Effect do
  @moduledoc """
  Builds and broadcasts a skill's no-damage effect (`SkillEffect`) to every
  player in view of its target.

  A skill shows its effect where its cast end shows it, from whichever session
  runs the cast, so every caster kind (player, monster, homunculus, NPC) shows
  the same packet. The skill's declared `effect_source` and `effect_level`
  (`Skill.Definition`) decide the source id and the level display; the skill
  passes the level number (the level or an amount such as the healed HP) and
  the outcome that decides the result.
  """

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Ref

  @typedoc "What the effect reports: a started or ended status, or a refusal."
  @type outcome :: :ok | {:ok, term()} | {:error, term()} | {:error, term(), term()}

  @typedoc """
  The unit the effect shows on: the caster itself, a unit target, or the
  monster executor's raw `{:unit, unit_type, id}` target.
  """
  @type target :: :self | {:unit, integer() | Ref.t()} | {:unit, atom(), integer()}

  @doc """
  Shows `definition`'s own effect on `target`; `number` is the level or the
  skill's amount.

  The source is the target when the skill declares `effect_source: :target`,
  else the caster. The result is 0 for an error outcome and 1 otherwise. The
  effect reaches the players around the target, or around the caster when the
  target has no position.
  """
  @spec show(Active.caster(), target(), non_neg_integer(), Definition.t(), outcome()) :: :ok
  def show(caster, target, number, definition, outcome \\ :ok) do
    adapter = Caster.for(caster)
    caster_id = adapter.id(caster)
    {target_id, target_ref} = target_of(caster_id, target)

    source_id =
      if Definition.effect_source(definition) == :target, do: target_id, else: caster_id

    {map_name, x, y} =
      case origin(target_ref) do
        {:ok, origin} -> origin
        :error -> adapter.position(caster)
      end

    send_effect({map_name, x, y}, %{
      skill_id: definition.id,
      level: number,
      level_display: definition.effect_level,
      src_id: source_id,
      target_id: target_id,
      result: result(outcome)
    })
  end

  @doc "Shows an unconditional support effect on a skill unit without changing it."
  @spec show_on_cell(Active.caster(), {:unit, integer()}, pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
  def show_on_cell(caster, target, level, definition) do
    show(caster, target, level, definition)
    {:ok, caster}
  end

  @doc "Shows the refused status start on a skill unit without failing the paid cast."
  @spec show_refusal_on_cell(Active.caster(), {:unit, integer()}, pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
  def show_refusal_on_cell(caster, target, level, definition) do
    show(caster, target, level, definition, {:error, :invalid_target})
    {:ok, caster}
  end

  @doc """
  Shows another skill's effect around `target` (a heal number); `source_id` 0
  means no source. `outcome` decides the result as it does for `show/5`.

  Takes no caster, so the session that settles the number can send it. Sends
  nothing when the target has no position.
  """
  @spec show_as(non_neg_integer(), Ref.t(), integer(), non_neg_integer(), outcome()) :: :ok
  def show_as(source_id, {_type, target_id} = target, skill_id, number, outcome \\ :ok) do
    case origin(target) do
      {:ok, origin} ->
        send_effect(origin, %{
          skill_id: skill_id,
          level: number,
          level_display: :level,
          src_id: source_id,
          target_id: target_id,
          result: result(outcome)
        })

      :error ->
        :ok
    end
  end

  defp send_effect({map_name, x, y}, fields) do
    Broadcast.to_in_range(map_name, x, y, Config.view_range(), %SkillEffect{
      skill_id: fields.skill_id,
      level: fields.level,
      level_display: level_display(fields.level_display),
      src_id: fields.src_id,
      target_id: fields.target_id,
      result: fields.result
    })
  end

  defp target_of(caster_id, :self), do: {caster_id, :self}
  defp target_of(_caster_id, {:unit, {_type, id} = ref}), do: {id, ref}
  defp target_of(_caster_id, {:unit, id}) when is_integer(id), do: {id, id}
  defp target_of(_caster_id, {:unit, type, id}), do: {id, {type, id}}

  defp origin(:self), do: :error

  defp origin(ref) do
    case unit_position(ref) do
      {:ok, {x, y, map_name}} -> {:ok, {map_name, x, y}}
      {:error, _reason} -> :error
    end
  end

  # A skill unit's cell is read from storage, so a busy unit manager never
  # holds up the caster.
  defp unit_position({:skill_unit, cell_id}), do: skill_unit_position(cell_id)

  defp unit_position(ref) do
    if is_integer(ref) and CombatTarget.target?(ref),
      do: skill_unit_position(ref),
      else: CastConditions.resolve_unit_position(ref)
  end

  defp skill_unit_position(cell_id) do
    with {:ok, :skill_unit, position} <- CombatTarget.present_position(cell_id),
         do: {:ok, position}
  end

  defp level_display(:level), do: :SKILL_LEVEL_DISPLAY_LEVEL
  defp level_display(:unleveled), do: :SKILL_LEVEL_DISPLAY_UNLEVELED

  defp result({:error, _reason}), do: 0
  defp result({:error, _reason, _events}), do: 0
  defp result(_success), do: 1
end
