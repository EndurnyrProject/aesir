defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfSprinklesand do
  @moduledoc """
  Sand Attack (TF_SPRINKLESAND). Earth-element weapon strike that can blind.

  130% weapon damage, earth element, no crit, range 1. On a
  connecting hit it rolls 20% to apply `sc_blind` for 18000 ms.

  Renewal and pre-renewal agree on the hit: 130% earth-element weapon damage at one cell, blinding 20% of the time from a player and 15% from a monster. The blind lasts 18 s in renewal and 30 s in pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 149,
    name: :tf_sprinklesand,
    shows_own_effect: true,
    ignore_edp: true,
    ignore_atk_card: [renewal: false, pre_renewal: true],
    requires: [],
    display_name: "Sand Attack",
    max_level: 1,
    duration2: [renewal: [18_000], pre_renewal: [30_000]],
    target_type: :target_enemy,
    damage_type: :damage,
    element: :earth,
    range: 1,
    sp_cost: [9],
    quest_skill: true,
    quest_owner_job: :thief

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @player_blind_chance 20
  @mob_blind_chance 15

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 130,
      element: :earth,
      skip_crit: true,
      notify_on_survive: {self(), __MODULE__, {target_ref(target), level}}
    ]

    with :ok <- Combat.execute_skill_attack(caster, target, opts), do: {:ok, caster}
  end

  @doc """
  Rolls the blind on a target a connected hit left alive, once its notice
  reaches the caster's session.
  """
  @impl Active
  def deferred({target, level}, caster), do: maybe_blind(caster, target, level)

  defp maybe_blind(caster, target, level) do
    {unit_type, unit_id} = target_ref(target)
    {source_type, source_id} = source_ref(caster)

    StatusInterpreter.apply_status(unit_type, unit_id, :sc_blind,
      val1: level,
      duration: blind_duration_ms(),
      success_rate: blind_chance(caster),
      caster_id: source_id,
      source_type: source_type
    )

    :ok
  end

  defp blind_chance(%{character_id: _}), do: @player_blind_chance
  defp blind_chance(_non_player), do: @mob_blind_chance

  defp blind_duration_ms do
    case GameMode.mode() do
      :renewal -> 18_000
      :pre_renewal -> 30_000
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
