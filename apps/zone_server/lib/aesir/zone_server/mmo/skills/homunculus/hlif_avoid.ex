defmodule Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifAvoid do
  @moduledoc """
  Urgent Escape (HLIF_AVOID). Increases movement speed for Lif and its owner,
  with the larger bonus applying to Lif.

  Both modes: the use checks its owner as `Shared.HomunculusMaster` does; a dead
  owner does not refuse it, the cast spends its SP and starts and shows
  nothing.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 8_002,
    name: :hlif_avoid,
    hit: :normal,
    display_name: "Urgent Escape",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: [20, 25, 30, 35, 40],
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(35_000, 5)],
    after_cast_walk_delay: List.duplicate(1_000, 5),
    cooldown: List.duplicate(35_000, 5),
    duration: [40_000, 35_000, 30_000, 25_000, 20_000],
    status: :sc_avoid,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skills.Shared.HomunculusMaster
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState

  @behaviour Active

  @impl Active
  def validate(%HomunculusState{} = caster, :self, level, definition) do
    with {:ok, _owner} <- HomunculusMaster.check(caster, level, definition), do: :ok
  end

  @impl Active
  def cast(%HomunculusState{} = caster, :self, level, definition) do
    if HomunculusMaster.owner_dead?(caster),
      do: {:ok, caster},
      else: start(caster, level, definition)
  end

  defp start(caster, level, definition) do
    duration = Definition.table_at_level(definition.duration, level)

    common = [
      val1: level,
      caster_id: caster.world_gid,
      source_type: :homunculus,
      duration: duration
    ]

    StatusInterpreter.apply_status(
      :player,
      caster.owner_character_id,
      :sc_avoid,
      common |> Keyword.put(:val2, 10 * level) |> Keyword.put(:owner_refresh, :notify)
    )

    started =
      StatusInterpreter.apply_status(
        :homunculus,
        caster.world_gid,
        :sc_avoid,
        Keyword.put(common, :val2, 40 * level)
      )

    Effect.show(caster, :self, level, definition, started)

    {:ok, caster}
  end
end
