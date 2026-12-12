defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsPoisonreact do
  @moduledoc """
  Poison React (AS_POISONREACT). Arms a counter stance for 15 s plus 5 s per level
  (capped at 60 s) and 25 to 60 SP: ordinary hits are answered half the time by a
  level 5 Envenom for level/2 charges, and a poison-element attack switches the
  stance to one boosted swing (+30% per level) that poisons half the time for 60 s.

  Renewal and pre-renewal agree.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 139,
    name: :as_poisonreact,
    shows_own_effect: true,
    effect_source: :caster,
    status: :sc_poisonreact,
    display_name: "Poison React",
    max_level: 10,
    duration2: List.duplicate(60_000, 10),
    target_type: :self,
    damage_type: :damage,
    sp_cost: [25, 30, 35, 40, 45, 50, 55, 60, 45, 45],
    duration: [
      20_000,
      25_000,
      30_000,
      35_000,
      40_000,
      45_000,
      50_000,
      55_000,
      60_000,
      60_000
    ]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%PlayerState{character_id: caster_id} = caster, :self, level, definition) do
    outcome =
      StatusInterpreter.apply_status(:player, caster_id, :sc_poisonreact,
        val1: level,
        duration: Definition.table_at_level(definition.duration, level),
        caster_id: caster_id,
        source_type: :player
      )

    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}
end
