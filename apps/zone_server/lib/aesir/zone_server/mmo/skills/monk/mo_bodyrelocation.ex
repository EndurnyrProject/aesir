defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoBodyrelocation do
  @moduledoc """
  Snap (MO_BODYRELOCATION), a prevalidated same-map relocation.

  The player cast stages a `ForcedMovement` directive the session drains after
  commitment. The mob cast (`mob_cast/5`, an imported `MO_BODYRELOCATION` row)
  has no session to drain a directive, so it commits the relocation through the
  mob's own authoritative single-writer path instead - see `mob_cast/5`.

  Both modes cost 14 SP and one sphere (none under Fury) with an 18-cell reach.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 264,
    name: :mo_bodyrelocation,
    requires: [],
    display_name: "Snap",
    max_level: 1,
    target_type: :ground,
    damage_type: :no_damage,
    range: 18,
    sp_cost: [14],
    sphere_cost: [1],
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Formulas
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec validate(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  # The reference re-checks the destination inside its implementation only, so
  # a ground cast is never refused here.
  def validate(_caster, {:ground, _x, _y}, _level, _definition), do: :ok

  def validate(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @impl Active
  @spec dynamic_cost(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) :: Cost.t()
  def dynamic_cost(%{character_id: character_id}, _target, _level, _definition) do
    %Cost{
      sp: Formulas.snap_sp_cost(),
      spheres: Formulas.snap_sphere_cost(fury_active?(character_id))
    }
  end

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(caster, {:ground, x, y}, _level, _definition) do
    # A refused destination leaves the caster where they stand and the cast
    # keeps its requirement.
    case ForcedMovement.plan(caster, x, y, path: :line) do
      {:ok, directive} ->
        {:ok, PlayerState.put_pending_forced_movement(caster, directive)}

      {:error, reason} ->
        {:ok, ForcedMovement.refused(caster, reason)}
    end
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @doc """
  Mob caster path for Snap: every imported `MO_BODYRELOCATION` row carries
  `target: target`, so the cast start pins the target's cell then, and the mob
  relocates onto that cell when the cast ends (units never block the move).

  There is no mob session to drain a staged directive, so the move commits
  through the mob's own authoritative relocation envelope: the same
  `{:movement, {:knocked_back, x, y}}` single-writer reposition knockback uses,
  dispatched to the owning `MobSession` so it (not this call) writes the new
  cell and re-syncs the spatial index. The destination follows the player rules -
  a passable cell on a clear straight line - and a refused destination leaves
  the mob in place but still stops its walk and its attack.
  """
  @impl Active
  @spec mob_cast(MobState.t(), tuple(), pos_integer(), Definition.t(), map()) ::
          :ok | {:ok, MobState.t()}
  def mob_cast(%MobState{} = caster, {:ground, tx, ty, _area}, _level, _definition, _row) do
    case ForcedMovement.plan(caster, tx, ty, path: :line) do
      {:ok, _directive} ->
        _ = Knockback.relocate(:mob, caster.instance_id, tx, ty)
        :ok

      {:error, reason} ->
        {:ok, ForcedMovement.refused(caster, reason)}
    end
  end

  def mob_cast(%MobState{}, _target, _level, _definition, _row), do: :ok

  defp fury_active?(character_id) do
    case StatusStorage.get_status(:player, character_id, :sc_explosionspirits) do
      %{expires_at: nil} -> true
      %{expires_at: expires_at} when is_integer(expires_at) -> expires_at > monotonic_now()
      _status -> false
    end
  end

  defp monotonic_now, do: System.monotonic_time(:millisecond)
end
