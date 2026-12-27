defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgFusion do
  @moduledoc "Union spends SP even on a refused activation. Ending it needs neither SP nor Spirit."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 444,
    name: :sg_fusion,
    display_name: "Union of the Sun Moon and Stars",
    max_level: 1,
    target_type: :self,
    damage_kind: :misc,
    damage_type: :no_damage,
    toggleable: true,
    status: :sc_fusion,
    sp_cost: [100],
    after_cast_delay: [renewal: [0], pre_renewal: [1_000]]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  @behaviour Active

  @impl Active
  def begin_attempt(%PlayerState{} = player, _, level, definition) do
    if SoulLink.held?({:player, player.character_id}, :star_gladiator) do
      {:ok, player}
    else
      amount = Cost.resolve_sp(player, definition, level)

      if player.stats.current_state.sp < amount,
        do: {:error, :insufficient_sp},
        else: {:error, {:sp_penalty, :skill_failed, amount}}
    end
  end

  @impl Active
  def cast(player, :self, level, definition) do
    result =
      Interpreter.toggle_status(:player, player.character_id, definition.status,
        val1: level,
        duration: 600_000,
        caster_id: player.character_id,
        source_type: :player
      )

    Effect.show(player, :self, level, definition, result)
    {:ok, player}
  end
end
