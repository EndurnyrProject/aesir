defmodule Aesir.ZoneServer.Mmo.Skills.Shared.Envenom do
  @moduledoc """
  Shared Envenom weapon hit and Poison rider.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @spec execute(map(), integer() | {atom(), integer()}, pos_integer()) ::
          {:ok, map()} | {:error, atom()}
  def execute(caster, target, level) do
    opts = [
      skill_id: 52,
      skill_level: level,
      skill_ratio: 100,
      envenom_atk: 15 * level,
      element: :poison,
      skip_crit: true,
      skip_range: true,
      notify_on_survive: {session(caster), __MODULE__, {target_ref(target), level}}
    ]

    with :ok <- Combat.execute_skill_attack(caster, target, opts), do: {:ok, caster}
  end

  @doc """
  Rolls Poison on a target a connected hit left alive, once its notice reaches
  the caster's session.
  """
  @spec deferred({{atom(), integer()}, pos_integer()}, struct()) :: :ok
  def deferred({target, level}, caster), do: maybe_poison(caster, target, level)

  # Poison React's counter strikes from the attacker's process, so the notice
  # names the caster's own session.
  defp session(caster), do: caster.__struct__.get_process_pid(caster) || self()

  defp maybe_poison(caster, target, level) do
    {unit_type, unit_id} = target_ref(target)
    {source_type, source_id} = source_ref(caster)

    result =
      StatusInterpreter.apply_status(unit_type, unit_id, :sc_poison,
        val1: level,
        duration: poison_duration_ms(),
        success_rate: 4 * level + 10,
        caster_id: source_id,
        source_type: source_type
      )

    # A player learns of a Poison that did not take.
    if result != :ok and source_type == :player,
      do: SkillHandler.report_cast_failure(52, source_id, :skill_failed)

    :ok
  end

  defp poison_duration_ms do
    case GameMode.mode() do
      :renewal -> 18_000
      :pre_renewal -> 60_000
    end
  end

  defp source_ref(%{character_id: unit_id}), do: {:player, unit_id}
  defp source_ref(%{instance_id: unit_id}), do: {:mob, unit_id}
  defp source_ref(%{world_gid: unit_id}), do: {:homunculus, unit_id}

  defp target_ref({unit_type, unit_id}), do: {unit_type, unit_id}

  defp target_ref(target_id) do
    if UnitRegistry.unit_exists?(:mob, target_id),
      do: {:mob, target_id},
      else: {:player, target_id}
  end
end
