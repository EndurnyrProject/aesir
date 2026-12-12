defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjShadowjump do
  @moduledoc """
  Shadow Leap (NJ_SHADOWJUMP) moves a hidden caster to a ground cell, then
  always ends its Hiding.

  A player's cast begins only from Hiding (the generic failure otherwise,
  nothing spent); completion does not check it again. Both modes cost 10 SP
  with a 1 s after-cast delay; the range is 6 to 10 cells in renewal and 5 to
  9 in pre-renewal.

  When the cell is walkable and the siege gate passes (no battleground, no
  siege map, no Root Twist), the caster moves there without a path check,
  still hidden, so the landing runs the cell's NPC touch but not its hidden
  warps or ground units; ending Hiding afterwards re-runs only the touch and
  warp check. A warp the landing fires relocates the caster and Hiding still
  ends. Otherwise the caster stays where it stands, the cost and delay stay
  spent, and Hiding still ends.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 529,
    name: :nj_shadowjump,
    shows_own_effect: true,
    requires: [],
    display_name: "Shadow Leap",
    max_level: 5,
    target_type: :ground,
    damage_type: :no_damage,
    damage_kind: :none,
    range: [renewal: [6, 7, 8, 9, 10], pre_renewal: [5, 6, 7, 8, 9]],
    sp_cost: List.duplicate(10, 5),
    after_cast_delay: List.duplicate(1_000, 5),
    allow_when_hidden: true

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @doc "A player's cast starts only from Hiding (the generic failure otherwise)."
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :hiding_required}
  def begin_attempt(%PlayerState{character_id: id} = caster, _target, _level, _definition) do
    if StatusStorage.has_status?(:player, id, :sc_hiding),
      do: {:ok, caster},
      else: {:error, :hiding_required}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def cast(caster, {:ground, x, y}, _level, _definition) do
    case leap(caster, x, y) do
      {:ok, directive} ->
        {:ok, land(caster, directive)}

      {:error, _refused} ->
        end_hiding(caster)
        {:ok, caster}
    end
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  defp leap(%{map_name: map_name} = caster, x, y) do
    if Cell.traversable?(map_name, x, y),
      do: ForcedMovement.plan(caster, x, y, path: :none, gate: :siege),
      else: {:error, :unreachable}
  end

  # A player lands when the cast commits and ends Hiding as the landing's
  # step, even after a warp the landing fires. A monster casts in its own
  # session, so it lands still hidden and then ends Hiding right away.
  defp land(%PlayerState{} = caster, directive),
    do:
      PlayerState.put_pending_forced_movement(caster, %{
        directive
        | then: [{:end_status, :sc_hiding}],
          run_steps_after_warp: true
      })

  defp land(%MobState{} = caster, %ForcedMovement{x: x, y: y}) do
    landed = MovementHandler.relocate(caster, x, y)
    end_hiding(landed)
    landed
  end

  defp end_hiding(%PlayerState{character_id: id}),
    do: StatusInterpreter.remove_status(:player, id, :sc_hiding)

  defp end_hiding(%MobState{instance_id: id}),
    do: StatusInterpreter.remove_status(:mob, id, :sc_hiding)
end
