defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsMaximize do
  @moduledoc """
  Maximize Power (BS_MAXIMIZE). Toggles maximum weapon damage: while active every
  weapon hit rolls its top damage, natural SP regeneration stops, and one SP drains
  every level seconds; casting again ends it. Costs 10 SP.

  Renewal and pre-renewal agree.
  """

  # Requirement gap closed: this player-only cast crashes when invoked by a mob.
  use Aesir.ZoneServer.Mmo.Skill,
    id: 114,
    name: :bs_maximize,
    requires: [:player_state],
    display_name: "Maximize Power",
    max_level: 5,
    target_type: :self,
    shows_own_effect: true,
    sp_cost: [10],
    duration: [1_000, 2_000, 3_000, 4_000, 5_000],
    status: :sc_maximizepower,
    toggleable: true

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), :self, pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, :self, level, definition) do
    outcome =
      StatusInterpreter.toggle_status(:player, caster_id, :sc_maximizepower, tick: level * 1_000)

    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
