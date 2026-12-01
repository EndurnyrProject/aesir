defmodule Aesir.ZoneServer.Mmo.Combat.SwingImpact do
  @moduledoc "The original target and travel tolerance of an ordinary player swing."

  use TypedStruct

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref

  @travel_tolerance 14

  typedstruct enforce: true do
    field :token, reference()
    field :target, Ref.t()
    field :target_pid, pid()
    field :started_at, integer()
    field :max_distance, non_neg_integer()
  end

  @doc "Record the target's incarnation and the distance the hit can cover at impact."
  @spec capture({integer(), integer()}, Combatant.t(), pid()) :: t()
  def capture({x, y}, %Combatant{position: {tx, ty}} = target, pid) do
    %__MODULE__{
      token: make_ref(),
      target: {target.unit_type, target.unit_id},
      target_pid: pid,
      started_at: System.monotonic_time(:millisecond),
      max_distance: Geometry.chebyshev_distance(x, y, tx, ty) + @travel_tolerance
    }
  end

  @doc "Resolves the hit against the current map and target, not its launch snapshot."
  @spec resolve(t(), PlayerState.t()) :: {:ok, pid(), struct(), atom()} | :discard
  def resolve(
        %__MODULE__{target: target, target_pid: pid, max_distance: reach},
        %PlayerState{} = source
      ) do
    with nil <- source.pending_map_load,
         {:ok, ^pid, unit, kind} <- TargetResolver.resolve(target),
         :ok <- TargetResolver.ensure_targetable(unit, kind),
         {:ok, ^kind, {x, y, map}} <- TargetResolver.resolve_target_position(target),
         true <-
           source.map_name == map and
             Geometry.chebyshev_distance(source.x, source.y, x, y) <= reach,
         false <- Invincibility.active?(unit) do
      {:ok, pid, unit, kind}
    else
      _unavailable -> :discard
    end
  end
end
