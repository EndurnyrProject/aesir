defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.Comfort do
  @moduledoc "Comfort checks the day once at cast start and snapshots the caster's stats at completion."
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Calendar
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Miracle
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @doc "Only players need a designated map and day."
  @spec begin_attempt(Active.caster(), StarGladiator.slot()) ::
          {:ok, Active.caster()} | {:error, :failed}
  def begin_attempt(%MobState{} = mob, _), do: {:ok, mob}

  def begin_attempt(%PlayerState{} = player, slot) do
    influence = if Miracle.active?(player.character_id), do: :miracle, else: :normal

    if StarGladiator.comfort?(
         player.star_gladiator,
         slot,
         player.map_name,
         Calendar.today(),
         influence
       ), do: {:ok, player}, else: {:error, :failed}
  end

  @doc "Stores the bonus in the effect, so later stat changes cannot alter it."
  @spec cast(Active.caster(), pos_integer(), Definition.t(), pos_integer()) ::
          {:ok, Active.caster()}
  def cast(%module{} = caster, level, definition, divisor) do
    type = module.get_unit_type(caster)
    id = module.get_unit_id(caster)
    stats = module.get_stats(caster)
    sum = stats.base_level + stats.total_stats.dex + stats.total_stats.luk

    result =
      Interpreter.apply_status(type, id, definition.status,
        val1: level,
        val2: div(sum, divisor),
        caster_id: id,
        source_type: type,
        duration: Definition.table_at_level(definition.duration, level)
      )

    Effect.show(caster, :self, level, definition, result)
    {:ok, caster}
  end
end
