defmodule Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifChange do
  @moduledoc """
  Mental Change (HLIF_CHANGE). Temporarily increases evolved Lif's VIT and INT.
  Natural expiration is handled by the Homunculus status lifecycle.

  Pre-renewal: the cast first restores Lif's HP and SP to full, then starts
  the status, whether or not it starts.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 8_004,
    name: :hlif_change,
    hit: :normal,
    display_name: "Mental Change",
    max_level: 3,
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: List.duplicate(100, 3),
    duration: [60_000, 180_000, 300_000],
    after_cast_delay: [renewal: [], pre_renewal: [600_000, 900_000, 1_200_000]],
    after_cast_walk_delay: List.duplicate(1_000, 3),
    cooldown: [600_000, 900_000, 1_200_000],
    status: :sc_change,
    damage_kind: :none

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState

  @behaviour Active

  @impl Active
  def cast(%HomunculusState{world_gid: gid} = caster, :self, level, _definition) do
    if GameMode.mode() == :pre_renewal do
      missing = {:potion, caster.max_hp - caster.hp, caster.max_sp - caster.sp}

      {:local_effects, caster,
       [
         {:homunculus, {:apply_heal, gid, missing, {:homunculus, gid}}},
         {:homunculus, {:mental_change, gid, level}}
       ]}
    else
      start(caster, level)
      {:ok, caster}
    end
  end

  @doc "Starts Mental Change on `caster` and shows the start result."
  @spec start(HomunculusState.t(), pos_integer()) :: :ok
  def start(%HomunculusState{} = caster, level) do
    definition = definition()

    params = [
      val1: level,
      val2: 30 * level,
      val3: 20 * level,
      caster_id: caster.world_gid,
      source_type: :homunculus,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    started = StatusInterpreter.apply_status(:homunculus, caster.world_gid, :sc_change, params)
    Effect.show(caster, :self, level, definition, started)
  end
end
