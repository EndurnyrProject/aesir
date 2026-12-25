defmodule Aesir.ZoneServer.Mmo.Skill.KaSpell do
  @moduledoc """
  The target rule and cast shared by the Soul Linker's Ka- skills (Kaizel,
  Kaahi, Kaupe and Kaite), the same in both modes.

  A player may cast them on itself, its spouse, its child or a Soul Linker of
  any version, and on every player while holding the Soul Linker link. Any other
  target, a monster included, refuses the cast after its cost is paid: the
  caster is stunned for half a second, which its stun chance defense never
  avoids but its duration defense shortens, and sees the skill fail. Casters
  that are not players follow no such rule.
  """

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @stun_duration 500

  @doc """
  Starts `definition`'s status on an accepted target for the level's duration
  and shows the skill with the start's result. A status that does not start
  never fails the cast.
  """
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:failed, PlayerState.t(), :skill_failed}
  def cast(caster, target, level, definition) do
    {type, id} = target_ref = Active.target_unit_ref(caster, target)

    if accepts?(caster, target_ref) do
      {source_type, caster_id} = CastConditions.caster_ref(caster)

      outcome =
        StatusInterpreter.apply_status(type, id, definition.status,
          val1: level,
          caster_id: caster_id,
          source_type: source_type,
          duration: Definition.table_at_level(definition.duration, level)
        )

      Effect.show(caster, target, level, definition, outcome)
      {:ok, caster}
    else
      stun(caster, level)
      {:failed, caster, :skill_failed}
    end
  end

  @doc "A skill unit is no player, so a player's cast on one is refused."
  @spec cast_at_skill_unit(
          Active.caster(),
          {:unit, integer()},
          pos_integer(),
          Definition.t()
        ) :: {:ok, Active.caster()} | {:failed, PlayerState.t(), :skill_failed}
  def cast_at_skill_unit(caster, {:unit, cell_id}, level, definition),
    do: cast(caster, {:unit, {:skill_unit, cell_id}}, level, definition)

  @spec accepts?(Active.caster(), Ref.t()) :: boolean()
  defp accepts?(%PlayerState{character_id: id} = caster, {:player, target_id}) do
    target_id in [id, caster.partner_id, caster.child] or
      SoulLink.held?({:player, id}, :soul_linker) or soul_linker?(target_id)
  end

  defp accepts?(%PlayerState{}, _not_a_player), do: false
  defp accepts?(_caster, _target), do: true

  defp soul_linker?(player_id) do
    case UnitRegistry.get_unit(:player, player_id) do
      {:ok, {_module, %PlayerState{stats: %{progression: progression}}, _pid}} ->
        SoulLink.fits?(:soul_linker, progression.job_id, progression.base_level)

      {:error, :not_found} ->
        false
    end
  end

  defp stun(%PlayerState{character_id: id}, level) do
    StatusInterpreter.apply_status(:player, id, :sc_stun,
      val1: level,
      caster_id: id,
      source_type: :player,
      duration: @stun_duration,
      no_rate_def: true
    )
  end
end
