defmodule Aesir.ZoneServer.Mmo.Skills.Crusader.CrReflectshield do
  @moduledoc """
  Reflect Shield (CR_REFLECTSHIELD). A shield-gated toggle for 35 to 80 SP that
  reflects 10% plus 3% per level of every short-range physical hit back to the
  attacker. A player caster needs a shield; a mob caster skips the check. Re-casting
  turns it off, and Devotion mirrors it to devotees. A mob-skill row may target the
  caster by id; either shape toggles the caster. A caster under Dark Crow
  cannot raise it: the cast fails before the status starts and shows nothing;
  only a player caster is told.

  Renewal and pre-renewal agree.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 252,
    name: :cr_reflectshield,
    shows_own_effect: true,
    no_add_eff: true,
    requires: [],
    status: :sc_reflectshield,
    display_name: "Reflect Shield",
    max_level: 10,
    target_type: :self,
    damage_type: :no_damage,
    range: 0,
    sp_cost: [35, 40, 45, 50, 55, 60, 65, 70, 75, 80]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats

  @behaviour Active

  @doc "A player's cast starts only with a shield equipped, the generic failure otherwise."
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :requires_shield}
  def begin_attempt(%PlayerState{} = caster, _target, _level, _definition) do
    with :ok <- PlayerStats.validate_shield(caster.stats.equipment), do: {:ok, caster}
  end

  def begin_attempt(%MobState{} = caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:failed, Active.caster(), :skill_failed}
  def cast(caster, :self, level, definition), do: toggle(caster, level, definition)
  def cast(caster, {:unit, _id}, level, definition), do: toggle(caster, level, definition)

  @spec toggle(Active.caster(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:failed, Active.caster(), :skill_failed}
  defp toggle(caster, level, definition) do
    unit_type = caster.__struct__.get_unit_type(caster)
    unit_id = caster.__struct__.get_unit_id(caster)

    if StatusStorage.has_status?(unit_type, unit_id, :sc_darkcrow) do
      {:failed, caster, :skill_failed}
    else
      outcome =
        StatusInterpreter.apply_status(unit_type, unit_id, :sc_reflectshield, val1: level)

      Effect.show(caster, :self, level, definition, outcome)
      {:ok, caster}
    end
  end
end
